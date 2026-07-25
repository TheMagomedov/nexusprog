import Foundation
import NexusCore
import NexusDomain
import NexusPersistence

public struct StoredSpecialMediaSnapshot<Value: Equatable & Sendable>:
    Equatable, Sendable
{
    public let value: Value
    public let etag: String?

    public init(value: Value, etag: String?) {
        self.value = value
        self.etag = etag
    }
}

/// Typed feature boundary over the opaque NexusPersistence cache. A caller
/// must supply its current conversation on every access, preventing a
/// chat-bound token/validator from leaking into another chat.
public protocol SpecialMediaSnapshotRepository: Sendable {
    func eligibleConversation(
        accountID: AccountID
    ) async throws -> SpecialMediaConversationContext?

    func rememberEligibleConversation(
        _ conversation: SpecialMediaConversationContext
    ) async throws

    func gifSnapshot(
        conversation: SpecialMediaConversationContext
    ) async throws -> StoredSpecialMediaSnapshot<GIFLibrarySnapshot>?

    func replaceGIFSnapshot(
        _ snapshot: GIFLibrarySnapshot,
        etag: String?,
        conversation: SpecialMediaConversationContext
    ) async throws

    func removeGIFSnapshot(
        conversation: SpecialMediaConversationContext
    ) async throws

    /// Persists a rotated canonical document URL inside the complete GIF
    /// snapshot and returns the exact projection that committed.
    func persistRefreshedGIFDocument(
        _ document: MediaDocument,
        for item: GIFSearchItem,
        conversation: SpecialMediaConversationContext
    ) async throws -> StoredSpecialMediaSnapshot<GIFLibrarySnapshot>

    func stickerSnapshot(
        conversation: SpecialMediaConversationContext
    ) async throws -> StoredSpecialMediaSnapshot<StickerLibrarySnapshot>?

    func replaceStickerSnapshot(
        _ snapshot: StickerLibrarySnapshot,
        etag: String?,
        conversation: SpecialMediaConversationContext
    ) async throws

    /// Persists a rotated canonical document URL in every matching sticker
    /// shelf/pack before the picker is allowed to publish that URL.
    func persistRefreshedStickerDocument(
        _ document: MediaDocument,
        for item: StickerItem,
        conversation: SpecialMediaConversationContext
    ) async throws -> StoredSpecialMediaSnapshot<StickerLibrarySnapshot>
}

public extension SpecialMediaSnapshotRepository {
    func removeGIFSnapshot(
        conversation: SpecialMediaConversationContext
    ) async throws {
        _ = conversation
        throw NexusError.storage
    }

    func persistRefreshedGIFDocument(
        _ document: MediaDocument,
        for item: GIFSearchItem,
        conversation: SpecialMediaConversationContext
    ) async throws -> StoredSpecialMediaSnapshot<GIFLibrarySnapshot> {
        _ = document
        _ = item
        _ = conversation
        throw NexusError.storage
    }

    func persistRefreshedStickerDocument(
        _ document: MediaDocument,
        for item: StickerItem,
        conversation: SpecialMediaConversationContext
    ) async throws -> StoredSpecialMediaSnapshot<StickerLibrarySnapshot> {
        _ = document
        _ = item
        _ = conversation
        throw NexusError.storage
    }
}

/// Production adapter. Corrupt feature payloads are conditionally evicted and
/// treated as a cache miss. A snapshot owned by another conversation is only
/// ignored, while SQLite I/O failures still propagate.
public struct PersistentSpecialMediaSnapshotRepository:
    SpecialMediaSnapshotRepository, Sendable
{
    private let cache: any SpecialMediaSnapshotCache

    public init(cache: any SpecialMediaSnapshotCache) {
        self.cache = cache
    }

    public func eligibleConversation(
        accountID: AccountID
    ) async throws -> SpecialMediaConversationContext? {
        try Task.checkCancellation()
        guard let stored = try await cache.eligibleSpecialMediaContext(
            accountID: accountID
        ) else { return nil }
        try Task.checkCancellation()
        guard stored.isPlaintextEligible else { return nil }
        return SpecialMediaConversationContext(
            messaging: MessagingContext(
                accountID: stored.accountID,
                chatID: stored.chatID,
                currentUserID: stored.currentUserID,
                chatKind: stored.chatKind,
                role: stored.role
            ),
            isEndToEndEncrypted: stored.isEndToEndEncrypted
        )
    }

    public func rememberEligibleConversation(
        _ conversation: SpecialMediaConversationContext
    ) async throws {
        try Task.checkCancellation()
        try Self.requireEligible(conversation)
        try await cache.rememberEligibleSpecialMediaContext(
            Self.durableContext(conversation)
        )
        try Task.checkCancellation()
    }

    public func gifSnapshot(
        conversation: SpecialMediaConversationContext
    ) async throws -> StoredSpecialMediaSnapshot<GIFLibrarySnapshot>? {
        try Task.checkCancellation()
        try Self.requireEligible(conversation)
        let accountID = conversation.messaging.accountID
        guard let record = try await cache.specialMediaSnapshot(
            accountID: accountID,
            library: .gifs
        ) else { return nil }
        try Task.checkCancellation()
        guard record.accountID == accountID,
              record.context == Self.durableContext(conversation),
              record.library == .gifs
        else {
            // Another conversation may have become the retained context while
            // this read was queued. Its chat-bound snapshot is not ours to
            // consume or evict.
            return nil
        }
        do {
            let snapshot = try SpecialMediaSnapshotCodec.decodeGIF(
                record.payload
            )
            guard snapshot.hash == record.hash,
                  snapshot.revision == record.revision
            else { throw NexusError.decoding }
            try SpecialMediaSnapshotCodec.validateETag(record.etag)
            return StoredSpecialMediaSnapshot(
                value: snapshot,
                etag: record.etag
            )
        } catch {
            try Task.checkCancellation()
            _ = try await cache.compareAndRemoveSpecialMediaSnapshot(record)
            return nil
        }
    }

    public func replaceGIFSnapshot(
        _ snapshot: GIFLibrarySnapshot,
        etag: String?,
        conversation: SpecialMediaConversationContext
    ) async throws {
        try Task.checkCancellation()
        try Self.requireEligible(conversation)
        try SpecialMediaSnapshotCodec.validateETag(etag)
        let payload = try SpecialMediaSnapshotCodec.encodeGIF(snapshot)
        let accountID = conversation.messaging.accountID
        try Task.checkCancellation()
        try await cache.replaceSpecialMediaSnapshot(
            DurableSpecialMediaSnapshot(
                accountID: accountID,
                library: .gifs,
                context: Self.durableContext(conversation),
                hash: snapshot.hash,
                revision: snapshot.revision,
                etag: etag,
                payload: payload
            )
        )
        try Task.checkCancellation()
    }

    public func removeGIFSnapshot(
        conversation: SpecialMediaConversationContext
    ) async throws {
        try Task.checkCancellation()
        try Self.requireEligible(conversation)
        let accountID = conversation.messaging.accountID
        guard let record = try await cache.specialMediaSnapshot(
            accountID: accountID,
            library: .gifs
        ) else { return }
        try Task.checkCancellation()
        guard record.accountID == accountID,
              record.library == .gifs,
              record.context == Self.durableContext(conversation)
        else { return }
        _ = try await cache.compareAndRemoveSpecialMediaSnapshot(record)
        try Task.checkCancellation()
    }

    public func persistRefreshedGIFDocument(
        _ document: MediaDocument,
        for item: GIFSearchItem,
        conversation: SpecialMediaConversationContext
    ) async throws -> StoredSpecialMediaSnapshot<GIFLibrarySnapshot> {
        try Task.checkCancellation()
        try Self.requireEligible(conversation)
        let accountID = conversation.messaging.accountID
        let context = Self.durableContext(conversation)

        for _ in 0..<2 {
            try Task.checkCancellation()
            guard let record = try await cache.specialMediaSnapshot(
                accountID: accountID,
                library: .gifs
            ) else { throw NexusError.notFound }
            try Task.checkCancellation()
            guard record.accountID == accountID,
                  record.library == .gifs,
                  record.context == context
            else {
                throw NexusError.conflict(
                    code: "special_media_context_changed"
                )
            }
            let current = try SpecialMediaSnapshotCodec.decodeGIF(
                record.payload
            )
            guard current.hash == record.hash,
                  current.revision == record.revision
            else { throw NexusError.decoding }
            try SpecialMediaSnapshotCodec.validateETag(record.etag)
            let replacement = try current.replacingDocument(
                document,
                matching: item
            )
            if replacement == current {
                return StoredSpecialMediaSnapshot(
                    value: current,
                    etag: record.etag
                )
            }
            let payload = try SpecialMediaSnapshotCodec.encodeGIF(replacement)
            try Task.checkCancellation()
            let committed = try await cache
                .compareAndSwapSpecialMediaSnapshot(
                    DurableSpecialMediaSnapshot(
                        accountID: accountID,
                        library: .gifs,
                        context: context,
                        hash: record.hash,
                        revision: record.revision,
                        etag: record.etag,
                        payload: payload
                    ),
                    expectedPayload: record.payload
                )
            try Task.checkCancellation()
            if committed {
                return StoredSpecialMediaSnapshot(
                    value: replacement,
                    etag: record.etag
                )
            }
        }
        throw NexusError.conflict(code: "special_media_snapshot_raced")
    }

    public func stickerSnapshot(
        conversation: SpecialMediaConversationContext
    ) async throws -> StoredSpecialMediaSnapshot<StickerLibrarySnapshot>? {
        try Task.checkCancellation()
        try Self.requireEligible(conversation)
        let accountID = conversation.messaging.accountID
        guard let record = try await cache.specialMediaSnapshot(
            accountID: accountID,
            library: .stickers
        ) else { return nil }
        try Task.checkCancellation()
        guard record.accountID == accountID,
              record.context == Self.durableContext(conversation),
              record.library == .stickers
        else {
            // Never delete a snapshot retained for a different chat-bound
            // authorization context.
            return nil
        }
        do {
            let snapshot = try SpecialMediaSnapshotCodec.decodeStickers(
                record.payload
            )
            guard snapshot.hash == record.hash,
                  snapshot.revision == record.revision
            else { throw NexusError.decoding }
            try SpecialMediaSnapshotCodec.validateETag(record.etag)
            return StoredSpecialMediaSnapshot(
                value: snapshot,
                etag: record.etag
            )
        } catch {
            try Task.checkCancellation()
            _ = try await cache.compareAndRemoveSpecialMediaSnapshot(record)
            return nil
        }
    }

    public func replaceStickerSnapshot(
        _ snapshot: StickerLibrarySnapshot,
        etag: String?,
        conversation: SpecialMediaConversationContext
    ) async throws {
        try Task.checkCancellation()
        try Self.requireEligible(conversation)
        try SpecialMediaSnapshotCodec.validateETag(etag)
        let payload = try SpecialMediaSnapshotCodec.encodeStickers(snapshot)
        let accountID = conversation.messaging.accountID
        try Task.checkCancellation()
        try await cache.replaceSpecialMediaSnapshot(
            DurableSpecialMediaSnapshot(
                accountID: accountID,
                library: .stickers,
                context: Self.durableContext(conversation),
                hash: snapshot.hash,
                revision: snapshot.revision,
                etag: etag,
                payload: payload
            )
        )
        try Task.checkCancellation()
    }

    public func persistRefreshedStickerDocument(
        _ document: MediaDocument,
        for item: StickerItem,
        conversation: SpecialMediaConversationContext
    ) async throws -> StoredSpecialMediaSnapshot<StickerLibrarySnapshot> {
        try Task.checkCancellation()
        try Self.requireEligible(conversation)
        let accountID = conversation.messaging.accountID
        let context = Self.durableContext(conversation)

        for _ in 0..<2 {
            try Task.checkCancellation()
            guard let record = try await cache.specialMediaSnapshot(
                accountID: accountID,
                library: .stickers
            ) else { throw NexusError.notFound }
            try Task.checkCancellation()
            guard record.accountID == accountID,
                  record.library == .stickers,
                  record.context == context
            else {
                throw NexusError.conflict(
                    code: "special_media_context_changed"
                )
            }
            let current = try SpecialMediaSnapshotCodec.decodeStickers(
                record.payload
            )
            guard current.hash == record.hash,
                  current.revision == record.revision
            else { throw NexusError.decoding }
            try SpecialMediaSnapshotCodec.validateETag(record.etag)
            let replacement = try current.replacingDocument(
                document,
                matching: item
            )
            if replacement == current {
                return StoredSpecialMediaSnapshot(
                    value: current,
                    etag: record.etag
                )
            }
            let payload = try SpecialMediaSnapshotCodec.encodeStickers(
                replacement
            )
            try Task.checkCancellation()
            let committed = try await cache
                .compareAndSwapSpecialMediaSnapshot(
                    DurableSpecialMediaSnapshot(
                        accountID: accountID,
                        library: .stickers,
                        context: context,
                        hash: record.hash,
                        revision: record.revision,
                        etag: record.etag,
                        payload: payload
                    ),
                    expectedPayload: record.payload
                )
            try Task.checkCancellation()
            if committed {
                return StoredSpecialMediaSnapshot(
                    value: replacement,
                    etag: record.etag
                )
            }
        }
        throw NexusError.conflict(code: "special_media_snapshot_raced")
    }

    private static func requireEligible(
        _ conversation: SpecialMediaConversationContext
    ) throws {
        guard conversation.allowsPlainSpecialMedia else {
            throw NexusError.forbidden
        }
    }

    private static func durableContext(
        _ conversation: SpecialMediaConversationContext
    ) -> DurableSpecialMediaContext {
        DurableSpecialMediaContext(
            accountID: conversation.messaging.accountID,
            chatID: conversation.messaging.chatID,
            currentUserID: conversation.messaging.currentUserID,
            chatKind: conversation.messaging.chatKind,
            role: conversation.messaging.role,
            isEndToEndEncrypted: conversation.isEndToEndEncrypted
        )
    }
}

extension GIFSearchItem {
    func replacingDocument(_ document: MediaDocument) -> GIFSearchItem {
        GIFSearchItem(
            provider: provider,
            providerID: providerID,
            title: title,
            previewURL: previewURL,
            playbackURL: playbackURL,
            selectionToken: selectionToken,
            width: width,
            height: height,
            libraryID: libraryID,
            isFavorite: isFavorite,
            documentID: documentID,
            mimeType: mimeType,
            durationMilliseconds: durationMilliseconds,
            sizeBytes: sizeBytes,
            document: document
        )
    }
}

private extension GIFLibrarySnapshot {
    func replacingDocument(
        _ document: MediaDocument,
        matching item: GIFSearchItem
    ) throws -> GIFLibrarySnapshot {
        guard item.documentID == document.id else {
            throw NexusError.decoding
        }
        if let expected = item.document {
            try expected.requireSafeReplacement(by: document)
        } else {
            try document.requireSafeInitialProjection()
        }
        var matched = false
        let replace: (GIFSearchItem) throws -> GIFSearchItem = { candidate in
            guard candidate.id == item.id else { return candidate }
            guard candidate.documentID == document.id else {
                throw NexusError.decoding
            }
            if let current = candidate.document {
                guard current.id == document.id else {
                    throw NexusError.decoding
                }
                try current.requireSafeReplacement(by: document)
            } else {
                try document.requireSafeInitialProjection()
            }
            matched = true
            return candidate.replacingDocument(document)
        }
        let recent = try recent.map(replace)
        let favorites = try favorites.map(replace)
        guard matched else { throw NexusError.notFound }
        return GIFLibrarySnapshot(
            hash: hash,
            revision: revision,
            recent: recent,
            favorites: favorites
        )
    }
}

extension StickerItem {
    func replacingDocument(_ document: MediaDocument) -> StickerItem {
        StickerItem(
            id: id,
            packID: packID,
            emoji: emoji,
            imageURL: imageURL,
            mimeType: mimeType,
            width: width,
            height: height,
            isAnimated: isAnimated,
            sortOrder: sortOrder,
            keywords: keywords,
            isFavorite: isFavorite,
            documentID: documentID,
            format: format,
            document: document
        )
    }
}

private extension StickerPack {
    func replacingStickers(_ stickers: [StickerItem]) -> StickerPack {
        StickerPack(
            id: id,
            title: title,
            detail: detail,
            coverURL: coverURL,
            authorID: authorID,
            isOfficial: isOfficial,
            status: status,
            visibility: visibility,
            stickerCount: stickerCount,
            isInstalled: isInstalled,
            createdAt: createdAt,
            updatedAt: updatedAt,
            shortName: shortName,
            slug: slug,
            revision: revision,
            version: version,
            contentHash: contentHash,
            hash: hash,
            position: position,
            stickers: stickers
        )
    }
}

private extension StickerLibrarySnapshot {
    func replacingDocument(
        _ document: MediaDocument,
        matching item: StickerItem
    ) throws -> StickerLibrarySnapshot {
        guard item.documentID == document.id else {
            throw NexusError.decoding
        }
        if let expected = item.document {
            try expected.requireSafeReplacement(by: document)
        } else {
            try document.requireSafeInitialProjection()
        }
        var matched = false
        let replace: (StickerItem) throws -> StickerItem = { candidate in
            guard candidate.id == item.id,
                  candidate.packID == item.packID
            else { return candidate }
            guard candidate.documentID == document.id else {
                throw NexusError.decoding
            }
            if let current = candidate.document {
                guard current.id == document.id else {
                    throw NexusError.decoding
                }
                try current.requireSafeReplacement(by: document)
            } else {
                try document.requireSafeInitialProjection()
            }
            matched = true
            return candidate.replacingDocument(document)
        }
        let packs = try packs.map { pack in
            pack.replacingStickers(try pack.stickers.map(replace))
        }
        let recent = try recent.map(replace)
        let favorites = try favorites.map(replace)
        guard matched else { throw NexusError.notFound }
        return StickerLibrarySnapshot(
            hash: hash,
            revision: revision,
            packs: packs,
            recent: recent,
            favorites: favorites
        )
    }
}

extension MediaDocument {
    func requireSafeInitialProjection() throws {
        guard isReady, revision > 0 else { throw NexusError.decoding }
    }

    func requireSafeReplacement(by incoming: MediaDocument) throws {
        guard incoming.id == id,
              incoming.isReady,
              incoming.revision >= revision
        else { throw NexusError.decoding }
        if incoming.revision == revision {
            guard hasSameRevisionMetadata(as: incoming) else {
                throw NexusError.decoding
            }
        }
    }
}

private enum SpecialMediaSnapshotCodec {
    private static let maximumStringBytes = 2_048
    private static let maximumURLBytes = 4_096
    private static let maximumKeywords = 64
    private static let maximumDocumentVariants = 24

    static func encodeGIF(_ snapshot: GIFLibrarySnapshot) throws -> Data {
        try validate(snapshot)
        return try encode(snapshot)
    }

    static func decodeGIF(_ data: Data) throws -> GIFLibrarySnapshot {
        let value: GIFLibrarySnapshot = try decode(data)
        try validate(value)
        return value
    }

    static func encodeStickers(
        _ snapshot: StickerLibrarySnapshot
    ) throws -> Data {
        try validate(snapshot)
        return try encode(snapshot)
    }

    static func decodeStickers(
        _ data: Data
    ) throws -> StickerLibrarySnapshot {
        let value: StickerLibrarySnapshot = try decode(data)
        try validate(value)
        return value
    }

    static func validateETag(_ value: String?) throws {
        guard let value else { return }
        try safe(value, maximum: 1_024, allowsEmpty: false)
    }

    private static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data: Data
        do { data = try encoder.encode(value) }
        catch { throw NexusError.decoding }
        guard !data.isEmpty,
              data.count <= SpecialMediaLimits.maximumPersistedSnapshotBytes
        else { throw NexusError.decoding }
        return data
    }

    private static func decode<T: Decodable>(_ data: Data) throws -> T {
        guard !data.isEmpty,
              data.count <= SpecialMediaLimits.maximumPersistedSnapshotBytes
        else { throw NexusError.decoding }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do { return try decoder.decode(T.self, from: data) }
        catch { throw NexusError.decoding }
    }

    private static func validate(_ snapshot: GIFLibrarySnapshot) throws {
        try validateHashAndRevision(snapshot.hash, snapshot.revision)
        guard snapshot.recent.count
                <= SpecialMediaLimits.maximumPersistedGIFRecent,
              snapshot.favorites.count
                <= SpecialMediaLimits.maximumPersistedGIFFavorites
        else { throw NexusError.decoding }
        try unique(snapshot.recent.map(\.id))
        try unique(snapshot.favorites.map(\.id))
        for item in snapshot.recent + snapshot.favorites {
            try validate(item)
        }
    }

    private static func validate(_ item: GIFSearchItem) throws {
        guard !item.isKlipy,
              item.canBeStoredInLibrary,
              (1...16_384).contains(item.width),
              (1...16_384).contains(item.height),
              item.durationMilliseconds >= 0,
              item.sizeBytes >= 0
        else { throw NexusError.decoding }
        try safe(item.provider.rawValue, maximum: 64, allowsEmpty: false)
        try safe(item.providerID, maximum: 512, allowsEmpty: false)
        try safe(item.title, maximum: 1_024, allowsEmpty: true)
        try safe(
            item.selectionToken,
            maximum: SpecialMediaLimits.maximumSelectionTokenCharacters,
            allowsEmpty: false
        )
        try safe(item.mimeType, maximum: 128, allowsEmpty: false)
        if let value = item.libraryID {
            try safe(value, maximum: 512, allowsEmpty: false)
        }
        if let value = item.documentID {
            try safe(value, maximum: 512, allowsEmpty: false)
        }
        try persistableURL(item.previewURL)
        try persistableURL(item.playbackURL)
        try validate(item.document)
        if let documentID = item.documentID, let document = item.document {
            guard documentID == document.id else { throw NexusError.decoding }
        }
    }

    private static func validate(
        _ snapshot: StickerLibrarySnapshot
    ) throws {
        try validateHashAndRevision(snapshot.hash, snapshot.revision)
        guard snapshot.packs.count
                <= SpecialMediaLimits.maximumPersistedStickerPacks,
              snapshot.recent.count
                <= SpecialMediaLimits.maximumPersistedStickerRecent,
              snapshot.favorites.count
                <= SpecialMediaLimits.maximumPersistedStickerFavorites
        else { throw NexusError.decoding }
        try unique(snapshot.packs.map(\.id))
        try unique(snapshot.recent.map(\.id))
        try unique(snapshot.favorites.map(\.id))
        var total = 0
        for pack in snapshot.packs {
            total += pack.stickers.count
            guard total <= SpecialMediaLimits.maximumPersistedSnapshotStickers
            else { throw NexusError.decoding }
            try validate(pack)
        }
        for item in snapshot.recent + snapshot.favorites {
            try validate(item)
        }
    }

    private static func validate(_ pack: StickerPack) throws {
        guard pack.stickers.count
                <= SpecialMediaLimits.maximumPersistedStickersPerPack,
              (0...SpecialMediaLimits.maximumPersistedStickersPerPack)
                .contains(pack.stickerCount),
              pack.position >= 0,
              pack.revision.map({ $0 >= 0 }) ?? true,
              pack.version.map({ $0 >= 0 }) ?? true
        else { throw NexusError.decoding }
        try safe(pack.id, maximum: 512, allowsEmpty: false)
        try safe(pack.title, maximum: 512, allowsEmpty: false)
        if let value = pack.detail {
            try safe(value, maximum: maximumStringBytes, allowsEmpty: true)
        }
        if let value = pack.authorID {
            try safe(value, maximum: 512, allowsEmpty: false)
        }
        try safe(pack.status, maximum: 64, allowsEmpty: false)
        try safe(pack.visibility, maximum: 64, allowsEmpty: false)
        if let value = pack.shortName {
            try safe(value, maximum: 256, allowsEmpty: false)
        }
        if let value = pack.slug {
            try safe(value, maximum: 256, allowsEmpty: false)
        }
        if let value = pack.contentHash {
            try safe(value, maximum: 128, allowsEmpty: false)
        }
        if let value = pack.hash {
            try safe(value, maximum: 128, allowsEmpty: false)
        }
        if let cover = pack.coverURL { try persistableURL(cover) }
        try unique(pack.stickers.map(\.id))
        for item in pack.stickers {
            guard item.packID == pack.id else { throw NexusError.decoding }
            try validate(item)
        }
    }

    private static func validate(_ item: StickerItem) throws {
        guard item.width.map({ (1...16_384).contains($0) }) ?? true,
              item.height.map({ (1...16_384).contains($0) }) ?? true,
              item.sortOrder >= 0,
              item.keywords.count <= maximumKeywords
        else { throw NexusError.decoding }
        try safe(item.id, maximum: 512, allowsEmpty: false)
        try safe(item.packID, maximum: 512, allowsEmpty: false)
        if let value = item.emoji {
            try safe(value, maximum: 64, allowsEmpty: true)
        }
        try safe(item.mimeType, maximum: 128, allowsEmpty: false)
        try safe(item.format, maximum: 64, allowsEmpty: false)
        for keyword in item.keywords {
            try safe(keyword, maximum: 128, allowsEmpty: false)
        }
        if let value = item.documentID {
            try safe(value, maximum: 512, allowsEmpty: false)
        }
        try persistableURL(item.imageURL)
        try validate(item.document)
        if let documentID = item.documentID, let document = item.document {
            guard documentID == document.id else { throw NexusError.decoding }
        }
    }

    private static func validate(_ document: MediaDocument?) throws {
        guard let document else { return }
        guard document.revision > 0,
              document.width.map({ $0 > 0 }) ?? true,
              document.height.map({ $0 > 0 }) ?? true,
              document.durationMilliseconds.map({ $0 >= 0 }) ?? true,
              document.variants.count <= maximumDocumentVariants,
              document.attributes.count <= 64
        else { throw NexusError.decoding }
        try safe(document.id, maximum: 512, allowsEmpty: false)
        try safe(document.kind, maximum: 64, allowsEmpty: false)
        try safe(document.status, maximum: 64, allowsEmpty: false)
        if let file = document.primary { try validate(file) }
        for file in document.variants { try validate(file) }
    }

    private static func validate(_ file: MediaDocumentFile) throws {
        guard file.byteSize > 0,
              file.sha256.count == 64,
              file.sha256.allSatisfy({
                  $0.isNumber || ("a"..."f").contains(String($0))
              }),
              file.width.map({ $0 > 0 }) ?? true,
              file.height.map({ $0 > 0 }) ?? true,
              file.durationMilliseconds.map({ $0 >= 0 }) ?? true
        else { throw NexusError.decoding }
        try safe(file.role, maximum: 64, allowsEmpty: false)
        try safe(file.mimeType, maximum: 128, allowsEmpty: false)
        try persistableURL(file.url)
    }

    private static func validateHashAndRevision(
        _ hash: String,
        _ revision: Int
    ) throws {
        guard revision >= 0 else { throw NexusError.decoding }
        try safe(hash, maximum: 128, allowsEmpty: false)
    }

    private static func unique(_ values: [String]) throws {
        guard Set(values).count == values.count else {
            throw NexusError.decoding
        }
    }

    @discardableResult
    private static func safe(
        _ value: String,
        maximum: Int,
        allowsEmpty: Bool
    ) throws -> String {
        guard value.utf8.count <= maximum,
              (allowsEmpty || !value.isEmpty),
              !value.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              })
        else { throw NexusError.decoding }
        return value
    }

    private static func persistableURL(_ url: URL) throws {
        let raw = url.absoluteString
        guard !raw.isEmpty,
              raw.utf8.count <= maximumURLBytes,
              let components = URLComponents(
                  url: url,
                  resolvingAgainstBaseURL: false
              ),
              components.scheme?.lowercased() == "https",
              let host = components.host?.lowercased(),
              !host.isEmpty,
              host != KlipyMediaURLPolicy.host,
              components.user == nil,
              components.password == nil,
              components.fragment == nil,
              components.port == nil || components.port == 443,
              !raw.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              })
        else { throw NexusError.decoding }
    }
}
