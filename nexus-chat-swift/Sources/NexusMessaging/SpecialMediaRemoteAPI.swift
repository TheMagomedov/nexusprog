import Foundation
import NexusCore
import NexusDomain
import NexusNetworking

public protocol SpecialMediaBrowsingAPI: Sendable {
    func gifStatus(
        conversation: SpecialMediaConversationContext
    ) async throws -> GIFSearchPage

    func searchGIFs(
        conversation: SpecialMediaConversationContext,
        request: GIFSearchRequest
    ) async throws -> GIFSearchPage

    func trendingGIFs(
        conversation: SpecialMediaConversationContext,
        request: GIFTrendingRequest
    ) async throws -> GIFSearchPage

    func searchStickers(
        conversation: SpecialMediaConversationContext,
        request: StickerSearchRequest
    ) async throws -> StickerSearchPage
}

public protocol SpecialMediaRemoteAPI: SpecialMediaBrowsingAPI {
    func gifLibrary(
        conversation: SpecialMediaConversationContext,
        kind: GIFLibraryKind,
        limit: Int
    ) async throws -> GIFSearchPage

    func syncGIFLibrary(
        conversation: SpecialMediaConversationContext,
        hash: String?,
        etag: String?
    ) async throws -> SpecialMediaConditionalResult<GIFLibrarySnapshot>

    func favoriteGIF(
        conversation: SpecialMediaConversationContext,
        item: GIFSearchItem
    ) async throws -> GIFSearchItem

    func unfavoriteGIF(
        conversation: SpecialMediaConversationContext,
        libraryID: String
    ) async throws -> SpecialMediaAcknowledgement

    func reselectGIF(
        conversation: SpecialMediaConversationContext,
        libraryID: String
    ) async throws -> GIFSearchItem

    func stickerCatalog(
        conversation: SpecialMediaConversationContext,
        query: String?,
        limit: Int,
        offset: Int
    ) async throws -> [StickerPack]

    func installedStickerPacks(
        conversation: SpecialMediaConversationContext
    ) async throws -> [StickerPack]

    func stickerPack(
        conversation: SpecialMediaConversationContext,
        packID: String,
        etag: String?
    ) async throws -> SpecialMediaConditionalResult<StickerPackDetail>

    func syncStickerLibrary(
        conversation: SpecialMediaConversationContext,
        hash: String?,
        etag: String?
    ) async throws -> SpecialMediaConditionalResult<StickerLibrarySnapshot>

    func installStickerPack(
        conversation: SpecialMediaConversationContext,
        packID: String
    ) async throws -> SpecialMediaAcknowledgement

    func uninstallStickerPack(
        conversation: SpecialMediaConversationContext,
        packID: String
    ) async throws -> SpecialMediaAcknowledgement

    func reorderInstalledStickerPacks(
        conversation: SpecialMediaConversationContext,
        packIDs: [String]
    ) async throws -> SpecialMediaAcknowledgement

    func favoriteStickers(
        conversation: SpecialMediaConversationContext,
        limit: Int
    ) async throws -> [StickerItem]

    func recentStickers(
        conversation: SpecialMediaConversationContext,
        limit: Int
    ) async throws -> [StickerItem]

    func setStickerFavorite(
        conversation: SpecialMediaConversationContext,
        stickerID: String,
        isFavorite: Bool
    ) async throws -> SpecialMediaAcknowledgement

    func deleteRecentSticker(
        conversation: SpecialMediaConversationContext,
        stickerID: String
    ) async throws -> SpecialMediaAcknowledgement

    func clearRecentStickers(
        conversation: SpecialMediaConversationContext
    ) async throws -> SpecialMediaAcknowledgement

    /// Reads only the bounded commit proof returned by the backend lookup.
    /// This receipt intentionally has no message sequence or content.
    func messageCommitReceipt(
        conversation: SpecialMediaConversationContext,
        clientMessageID: ClientMessageID
    ) async throws -> MessageCommitReceipt?

    /// Fetches the authoritative full timeline projection for a positive
    /// commit receipt. Implementations must not synthesize message fields from
    /// the minimal receipt.
    func committedMessageProjection(
        conversation: SpecialMediaConversationContext,
        receipt: MessageCommitReceipt
    ) async throws -> Message

    func sendGIF(
        conversation: SpecialMediaConversationContext,
        item: GIFSearchItem,
        clientMessageID: ClientMessageID
    ) async throws -> Message

    /// Durable-outbox variant that consumes only the persisted opaque
    /// capability. Presentation/search metadata is not part of the POST body.
    func sendGIFCapability(
        conversation: SpecialMediaConversationContext,
        selectionToken: String,
        clientMessageID: ClientMessageID
    ) async throws -> Message

    func sendSticker(
        conversation: SpecialMediaConversationContext,
        stickerID: String,
        clientMessageID: ClientMessageID
    ) async throws -> Message
}

public extension SpecialMediaRemoteAPI {
    /// Existing non-live adapters remain source compatible, but durable retry
    /// fails closed until they implement reconciliation. Returning `nil` here
    /// would permit a blind duplicate POST after an app restart.
    func messageCommitReceipt(
        conversation: SpecialMediaConversationContext,
        clientMessageID: ClientMessageID
    ) async throws -> MessageCommitReceipt? {
        _ = conversation
        _ = clientMessageID
        throw NexusError.invariantViolation(
            "Сверка отложенной отправки не настроена"
        )
    }

    func committedMessageProjection(
        conversation: SpecialMediaConversationContext,
        receipt: MessageCommitReceipt
    ) async throws -> Message {
        _ = conversation
        _ = receipt
        throw NexusError.invariantViolation(
            "Проекция отложенной отправки не настроена"
        )
    }

    /// Source-compatible convenience for callers that previously requested a
    /// full message from the minimal lookup endpoint. The implementation now
    /// performs the required second authoritative read.
    func messageByClientTempID(
        conversation: SpecialMediaConversationContext,
        clientMessageID: ClientMessageID
    ) async throws -> Message? {
        guard let receipt = try await messageCommitReceipt(
            conversation: conversation,
            clientMessageID: clientMessageID
        ) else { return nil }
        return try await committedMessageProjection(
            conversation: conversation,
            receipt: receipt
        )
    }

    func sendGIFCapability(
        conversation: SpecialMediaConversationContext,
        selectionToken: String,
        clientMessageID: ClientMessageID
    ) async throws -> Message {
        _ = conversation
        _ = selectionToken
        _ = clientMessageID
        throw NexusError.invariantViolation(
            "Отложенная отправка GIF не настроена"
        )
    }
}

public struct LiveSpecialMediaRemoteAPI: SpecialMediaRemoteAPI, Sendable {
    private let client: any NexusHTTPClient
    private let mediaBaseURL: URL

    public init(client: any NexusHTTPClient, mediaBaseURL: URL) {
        self.client = client
        self.mediaBaseURL = mediaBaseURL
    }

    public func gifStatus(
        conversation: SpecialMediaConversationContext
    ) async throws -> GIFSearchPage {
        try SpecialMediaInput.requireAllowed(conversation)
        let response = try await send(
            APIRequest(
                method: .get,
                path: "/gifs/status",
                expectedAccountID: conversation.messaging.accountID
            )
        )
        try SpecialMediaResponse.require(response, status: 200)
        return try SpecialMediaWireCodec.gifPage(
            response.body,
            mediaBaseURL: mediaBaseURL,
            libraryOnly: false,
            validatesBrowsingIdentity: true
        )
    }

    public func searchGIFs(
        conversation: SpecialMediaConversationContext,
        request: GIFSearchRequest
    ) async throws -> GIFSearchPage {
        try SpecialMediaInput.requireAllowed(conversation)
        let chatID = try SpecialMediaInput.uuid(
            conversation.messaging.chatID.rawValue,
            field: "chat_id"
        )
        let query = try SpecialMediaInput.gifQuery(request.query)
        let limit = try SpecialMediaInput.gifLimit(request.limit)
        let position = try SpecialMediaInput.gifPosition(request.position)
        let locale = try SpecialMediaInput.locale(request.locale)
        let country = try SpecialMediaInput.country(request.country)
        struct Body: Encodable, Sendable {
            let chatID: String
            let query: String
            let limit: Int
            let position: String?
            let locale: String
            let country: String
        }
        let response = try await send(try APIRequest.json(
            method: .post,
            path: "/gifs/search",
            body: Body(
                chatID: chatID,
                query: query,
                limit: limit,
                position: position,
                locale: locale,
                country: country
            ),
            expectedAccountID: conversation.messaging.accountID
        ))
        try SpecialMediaResponse.require(response, status: 200)
        return try SpecialMediaWireCodec.gifPage(
            response.body,
            mediaBaseURL: mediaBaseURL,
            libraryOnly: false,
            validatesBrowsingIdentity: true
        )
    }

    public func trendingGIFs(
        conversation: SpecialMediaConversationContext,
        request: GIFTrendingRequest
    ) async throws -> GIFSearchPage {
        try SpecialMediaInput.requireAllowed(conversation)
        let chatID = try SpecialMediaInput.uuid(
            conversation.messaging.chatID.rawValue,
            field: "chat_id"
        )
        let limit = try SpecialMediaInput.gifLimit(request.limit)
        let position = try SpecialMediaInput.gifPosition(request.position)
        let locale = try SpecialMediaInput.locale(request.locale)
        let country = try SpecialMediaInput.country(request.country)
        struct Body: Encodable, Sendable {
            let chatID: String
            let limit: Int
            let position: String?
            let locale: String
            let country: String
        }
        let response = try await send(try APIRequest.json(
            method: .post,
            path: "/gifs/trending",
            body: Body(
                chatID: chatID,
                limit: limit,
                position: position,
                locale: locale,
                country: country
            ),
            expectedAccountID: conversation.messaging.accountID
        ))
        try SpecialMediaResponse.require(response, status: 200)
        return try SpecialMediaWireCodec.gifPage(
            response.body,
            mediaBaseURL: mediaBaseURL,
            libraryOnly: false,
            validatesBrowsingIdentity: true
        )
    }

    public func gifLibrary(
        conversation: SpecialMediaConversationContext,
        kind: GIFLibraryKind,
        limit: Int = 40
    ) async throws -> GIFSearchPage {
        try SpecialMediaInput.requireAllowed(conversation)
        let chatID = try SpecialMediaInput.uuid(
            conversation.messaging.chatID.rawValue,
            field: "chat_id"
        )
        guard (1...100).contains(limit) else {
            throw SpecialMediaInput.invalid("limit", "Допустимый лимит: 1…100")
        }
        let response = try await send(APIRequest(
            method: .get,
            path: "/gifs/library",
            query: [
                URLQueryItem(name: "chat_id", value: chatID),
                URLQueryItem(name: "kind", value: kind.rawValue),
                URLQueryItem(name: "limit", value: String(limit)),
            ],
            expectedAccountID: conversation.messaging.accountID
        ))
        try SpecialMediaResponse.require(response, status: 200)
        return try SpecialMediaWireCodec.gifPage(
            response.body,
            mediaBaseURL: mediaBaseURL,
            libraryOnly: true,
            validatesBrowsingIdentity: false
        )
    }

    public func syncGIFLibrary(
        conversation: SpecialMediaConversationContext,
        hash: String?,
        etag: String?
    ) async throws -> SpecialMediaConditionalResult<GIFLibrarySnapshot> {
        try SpecialMediaInput.requireAllowed(conversation)
        let chatID = try SpecialMediaInput.uuid(
            conversation.messaging.chatID.rawValue,
            field: "chat_id"
        )
        let hash = try SpecialMediaInput.hash(hash, requiresNonempty: true)
        let etag = try SpecialMediaInput.etag(etag)
        var query = [URLQueryItem(name: "chat_id", value: chatID)]
        if let hash { query.append(URLQueryItem(name: "hash", value: hash)) }
        var headers: [String: String] = [:]
        if let etag { headers["If-None-Match"] = etag }
        let response = try await send(APIRequest(
            method: .get,
            path: "/gifs/sync",
            query: query,
            headers: headers,
            expectedAccountID: conversation.messaging.accountID
        ))
        let responseETag = SpecialMediaResponse.etag(response)
        if response.statusCode == 304 {
            return .notModified(etag: responseETag ?? etag)
        }
        try SpecialMediaResponse.require(response, status: 200)
        let decoded = try SpecialMediaWireCodec.gifLibrarySnapshot(
            response.body,
            mediaBaseURL: mediaBaseURL
        )
        guard !decoded.notModified else {
            return .notModified(etag: responseETag ?? etag)
        }
        return .value(decoded.snapshot, etag: responseETag)
    }

    public func favoriteGIF(
        conversation: SpecialMediaConversationContext,
        item: GIFSearchItem
    ) async throws -> GIFSearchItem {
        try SpecialMediaInput.requireAllowed(conversation)
        guard item.canBeStoredInLibrary else { throw NexusError.forbidden }
        let chatID = try SpecialMediaInput.uuid(
            conversation.messaging.chatID.rawValue,
            field: "chat_id"
        )
        let token = try SpecialMediaInput.selectionToken(item.selectionToken)
        struct Body: Encodable, Sendable {
            let chatID: String
            let selectionToken: String
        }
        let response = try await send(try APIRequest.json(
            method: .put,
            path: "/gifs/favorites",
            body: Body(chatID: chatID, selectionToken: token),
            expectedAccountID: conversation.messaging.accountID
        ))
        try SpecialMediaResponse.require(response, status: 200)
        return try SpecialMediaWireCodec.gifItem(
            response.body,
            mediaBaseURL: mediaBaseURL,
            libraryOnly: true
        )
    }

    public func unfavoriteGIF(
        conversation: SpecialMediaConversationContext,
        libraryID: String
    ) async throws -> SpecialMediaAcknowledgement {
        try SpecialMediaInput.requireAllowed(conversation)
        let libraryID = try SpecialMediaInput.uuid(
            libraryID,
            field: "library_id"
        )
        return try await noContent(
            method: .delete,
            path: "/gifs/favorites/\(libraryID)",
            conversation: conversation
        )
    }

    public func reselectGIF(
        conversation: SpecialMediaConversationContext,
        libraryID: String
    ) async throws -> GIFSearchItem {
        try SpecialMediaInput.requireAllowed(conversation)
        let chatID = try SpecialMediaInput.uuid(
            conversation.messaging.chatID.rawValue,
            field: "chat_id"
        )
        let libraryID = try SpecialMediaInput.uuid(
            libraryID,
            field: "library_id"
        )
        struct Body: Encodable, Sendable {
            let chatID: String
            let libraryID: String
        }
        let response = try await send(try APIRequest.json(
            method: .post,
            path: "/gifs/reselect",
            body: Body(chatID: chatID, libraryID: libraryID),
            expectedAccountID: conversation.messaging.accountID
        ))
        try SpecialMediaResponse.require(response, status: 200)
        return try SpecialMediaWireCodec.gifItem(
            response.body,
            mediaBaseURL: mediaBaseURL,
            libraryOnly: true
        )
    }

    public func stickerCatalog(
        conversation: SpecialMediaConversationContext,
        query: String? = nil,
        limit: Int = 40,
        offset: Int = 0
    ) async throws -> [StickerPack] {
        try SpecialMediaInput.requireAllowed(conversation)
        let query = try SpecialMediaInput.optionalText(
            query,
            maximumScalars: 100,
            field: "query"
        )
        guard (1...100).contains(limit), (0...10_000).contains(offset) else {
            throw SpecialMediaInput.invalid(
                "pagination",
                "Некорректные параметры каталога"
            )
        }
        var items = [
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "offset", value: String(offset)),
        ]
        if let query { items.append(URLQueryItem(name: "query", value: query)) }
        let response = try await send(APIRequest(
            method: .get,
            path: "/stickers/catalog",
            query: items,
            expectedAccountID: conversation.messaging.accountID
        ))
        try SpecialMediaResponse.require(response, status: 200)
        return try SpecialMediaWireCodec.stickerPacks(
            response.body,
            mediaBaseURL: mediaBaseURL
        )
    }

    public func installedStickerPacks(
        conversation: SpecialMediaConversationContext
    ) async throws -> [StickerPack] {
        try SpecialMediaInput.requireAllowed(conversation)
        let response = try await send(APIRequest(
            method: .get,
            path: "/stickers/installed",
            expectedAccountID: conversation.messaging.accountID
        ))
        try SpecialMediaResponse.require(response, status: 200)
        return try SpecialMediaWireCodec.stickerPacks(
            response.body,
            mediaBaseURL: mediaBaseURL
        )
    }

    public func stickerPack(
        conversation: SpecialMediaConversationContext,
        packID: String,
        etag: String?
    ) async throws -> SpecialMediaConditionalResult<StickerPackDetail> {
        try SpecialMediaInput.requireAllowed(conversation)
        let packID = try SpecialMediaInput.uuid(packID, field: "pack_id")
        let etag = try SpecialMediaInput.etag(etag)
        var headers: [String: String] = [:]
        if let etag { headers["If-None-Match"] = etag }
        let response = try await send(APIRequest(
            method: .get,
            path: "/stickers/packs/\(packID)",
            headers: headers,
            expectedAccountID: conversation.messaging.accountID
        ))
        let responseETag = SpecialMediaResponse.etag(response)
        if response.statusCode == 304 {
            return .notModified(etag: responseETag ?? etag)
        }
        try SpecialMediaResponse.require(response, status: 200)
        return .value(
            try SpecialMediaWireCodec.stickerPackDetail(
                response.body,
                mediaBaseURL: mediaBaseURL
            ),
            etag: responseETag
        )
    }

    public func syncStickerLibrary(
        conversation: SpecialMediaConversationContext,
        hash: String?,
        etag: String?
    ) async throws -> SpecialMediaConditionalResult<StickerLibrarySnapshot> {
        try SpecialMediaInput.requireAllowed(conversation)
        let hash = try SpecialMediaInput.hash(hash, requiresNonempty: false)
        let etag = try SpecialMediaInput.etag(etag)
        var query: [URLQueryItem] = []
        if let hash { query.append(URLQueryItem(name: "hash", value: hash)) }
        var headers: [String: String] = [:]
        if let etag { headers["If-None-Match"] = etag }
        let response = try await send(APIRequest(
            method: .get,
            path: "/stickers/sync",
            query: query,
            headers: headers,
            expectedAccountID: conversation.messaging.accountID
        ))
        let responseETag = SpecialMediaResponse.etag(response)
        if response.statusCode == 304 {
            return .notModified(etag: responseETag ?? etag)
        }
        try SpecialMediaResponse.require(response, status: 200)
        let decoded = try SpecialMediaWireCodec.stickerSnapshot(
            response.body,
            mediaBaseURL: mediaBaseURL
        )
        guard !decoded.notModified else {
            return .notModified(etag: responseETag ?? etag)
        }
        return .value(decoded.snapshot, etag: responseETag)
    }

    public func searchStickers(
        conversation: SpecialMediaConversationContext,
        request: StickerSearchRequest
    ) async throws -> StickerSearchPage {
        try SpecialMediaInput.requireAllowed(conversation)
        let query = try SpecialMediaInput.optionalText(
            request.query,
            maximumScalars: SpecialMediaLimits.maximumStickerQueryScalars,
            field: "q"
        )
        let emoji = try SpecialMediaInput.optionalText(
            request.emoji,
            maximumScalars: SpecialMediaLimits.maximumStickerEmojiScalars,
            field: "emoji"
        )
        let language = try SpecialMediaInput.optionalCharacters(
            request.language,
            maximumCharacters: SpecialMediaLimits.maximumStickerLanguageCharacters,
            field: "lang"
        )
        let cursor = try SpecialMediaInput.optionalCharacters(
            request.cursor,
            maximumCharacters: SpecialMediaLimits.maximumStickerCursorCharacters,
            field: "cursor"
        )
        guard (1...SpecialMediaLimits.maximumStickerPageSize)
            .contains(request.limit)
        else {
            throw SpecialMediaInput.invalid("limit", "Допустимый лимит: 1…100")
        }
        var items = [URLQueryItem(
            name: "limit",
            value: String(request.limit)
        )]
        if let query { items.append(URLQueryItem(name: "q", value: query)) }
        if let emoji { items.append(URLQueryItem(name: "emoji", value: emoji)) }
        if let language { items.append(URLQueryItem(name: "lang", value: language)) }
        if let cursor { items.append(URLQueryItem(name: "cursor", value: cursor)) }
        let response = try await send(APIRequest(
            method: .get,
            path: "/stickers/search",
            query: items,
            expectedAccountID: conversation.messaging.accountID
        ))
        try SpecialMediaResponse.require(response, status: 200)
        return try SpecialMediaWireCodec.stickerSearchPage(
            response.body,
            mediaBaseURL: mediaBaseURL
        )
    }

    public func installStickerPack(
        conversation: SpecialMediaConversationContext,
        packID: String
    ) async throws -> SpecialMediaAcknowledgement {
        try SpecialMediaInput.requireAllowed(conversation)
        let packID = try SpecialMediaInput.uuid(packID, field: "pack_id")
        return try await noContent(
            method: .post,
            path: "/stickers/packs/\(packID)/install",
            conversation: conversation
        )
    }

    public func uninstallStickerPack(
        conversation: SpecialMediaConversationContext,
        packID: String
    ) async throws -> SpecialMediaAcknowledgement {
        try SpecialMediaInput.requireAllowed(conversation)
        let packID = try SpecialMediaInput.uuid(packID, field: "pack_id")
        return try await noContent(
            method: .delete,
            path: "/stickers/packs/\(packID)/install",
            conversation: conversation
        )
    }

    public func reorderInstalledStickerPacks(
        conversation: SpecialMediaConversationContext,
        packIDs: [String]
    ) async throws -> SpecialMediaAcknowledgement {
        try SpecialMediaInput.requireAllowed(conversation)
        guard packIDs.count <= SpecialMediaLimits.maximumInstalledPacks else {
            throw SpecialMediaInput.invalid("pack_ids", "Слишком много наборов")
        }
        let values = try packIDs.map {
            try SpecialMediaInput.uuid($0, field: "pack_ids")
        }
        guard Set(values).count == values.count else {
            throw SpecialMediaInput.invalid("pack_ids", "Наборы не должны повторяться")
        }
        struct Body: Encodable, Sendable { let packIds: [String] }
        let response = try await send(try APIRequest.json(
            method: .put,
            path: "/stickers/installed/order",
            body: Body(packIds: values),
            expectedAccountID: conversation.messaging.accountID
        ))
        try SpecialMediaResponse.require(response, status: 204)
        return .noContent
    }

    public func favoriteStickers(
        conversation: SpecialMediaConversationContext,
        limit: Int = 100
    ) async throws -> [StickerItem] {
        try SpecialMediaInput.requireAllowed(conversation)
        guard (1...200).contains(limit) else {
            throw SpecialMediaInput.invalid("limit", "Допустимый лимит: 1…200")
        }
        return try await stickerItems(
            path: "/stickers/favorites",
            limit: limit,
            conversation: conversation
        )
    }

    public func recentStickers(
        conversation: SpecialMediaConversationContext,
        limit: Int = 40
    ) async throws -> [StickerItem] {
        try SpecialMediaInput.requireAllowed(conversation)
        guard (1...100).contains(limit) else {
            throw SpecialMediaInput.invalid("limit", "Допустимый лимит: 1…100")
        }
        return try await stickerItems(
            path: "/stickers/recent",
            limit: limit,
            conversation: conversation
        )
    }

    public func setStickerFavorite(
        conversation: SpecialMediaConversationContext,
        stickerID: String,
        isFavorite: Bool
    ) async throws -> SpecialMediaAcknowledgement {
        try SpecialMediaInput.requireAllowed(conversation)
        let stickerID = try SpecialMediaInput.uuid(
            stickerID,
            field: "sticker_id"
        )
        return try await noContent(
            method: isFavorite ? .put : .delete,
            path: "/stickers/favorites/\(stickerID)",
            conversation: conversation
        )
    }

    public func deleteRecentSticker(
        conversation: SpecialMediaConversationContext,
        stickerID: String
    ) async throws -> SpecialMediaAcknowledgement {
        try SpecialMediaInput.requireAllowed(conversation)
        let stickerID = try SpecialMediaInput.uuid(
            stickerID,
            field: "sticker_id"
        )
        return try await noContent(
            method: .delete,
            path: "/stickers/recent/\(stickerID)",
            conversation: conversation
        )
    }

    public func clearRecentStickers(
        conversation: SpecialMediaConversationContext
    ) async throws -> SpecialMediaAcknowledgement {
        try SpecialMediaInput.requireAllowed(conversation)
        return try await noContent(
            method: .delete,
            path: "/stickers/recent",
            conversation: conversation
        )
    }

    public func messageCommitReceipt(
        conversation: SpecialMediaConversationContext,
        clientMessageID: ClientMessageID
    ) async throws -> MessageCommitReceipt? {
        try SpecialMediaInput.requireAllowed(conversation)
        _ = try SpecialMediaInput.uuid(
            conversation.messaging.chatID.rawValue,
            field: "chat_id"
        )
        _ = try SpecialMediaInput.clientMessageID(clientMessageID)
        return try await commitReconciler.receipt(
            context: conversation.messaging,
            clientMessageID: clientMessageID
        )
    }

    public func committedMessageProjection(
        conversation: SpecialMediaConversationContext,
        receipt: MessageCommitReceipt
    ) async throws -> Message {
        try SpecialMediaInput.requireAllowed(conversation)
        return try await commitReconciler.projection(
            context: conversation.messaging,
            receipt: receipt
        )
    }

    public func sendGIF(
        conversation: SpecialMediaConversationContext,
        item: GIFSearchItem,
        clientMessageID: ClientMessageID
    ) async throws -> Message {
        try await sendGIFCapability(
            conversation: conversation,
            selectionToken: item.selectionToken,
            clientMessageID: clientMessageID
        )
    }

    public func sendGIFCapability(
        conversation: SpecialMediaConversationContext,
        selectionToken: String,
        clientMessageID: ClientMessageID
    ) async throws -> Message {
        try SpecialMediaInput.requireAllowed(conversation)
        let chatID = try SpecialMediaInput.uuid(
            conversation.messaging.chatID.rawValue,
            field: "chat_id"
        )
        let token = try SpecialMediaInput.selectionToken(selectionToken)
        let clientID = try SpecialMediaInput.clientMessageID(clientMessageID)
        struct Body: Encodable, Sendable {
            let chatID: String
            let gifToken: String
            let clientTempID: String
        }
        return try await sendMessage(
            conversation: conversation,
            clientMessageID: clientMessageID,
            body: Body(
                chatID: chatID,
                gifToken: token,
                clientTempID: clientID
            )
        )
    }

    public func sendSticker(
        conversation: SpecialMediaConversationContext,
        stickerID: String,
        clientMessageID: ClientMessageID
    ) async throws -> Message {
        try SpecialMediaInput.requireAllowed(conversation)
        let chatID = try SpecialMediaInput.uuid(
            conversation.messaging.chatID.rawValue,
            field: "chat_id"
        )
        let stickerID = try SpecialMediaInput.uuid(
            stickerID,
            field: "sticker_id"
        )
        let clientID = try SpecialMediaInput.clientMessageID(clientMessageID)
        struct Body: Encodable, Sendable {
            let chatID: String
            let stickerID: String
            let clientTempID: String
        }
        return try await sendMessage(
            conversation: conversation,
            clientMessageID: clientMessageID,
            body: Body(
                chatID: chatID,
                stickerID: stickerID,
                clientTempID: clientID
            )
        )
    }

    private func send(_ request: APIRequest) async throws -> HTTPResponse {
        try await client.send(request)
    }

    private var commitReconciler: LiveMessageCommitReconciler {
        LiveMessageCommitReconciler(
            client: client,
            mediaBaseURL: mediaBaseURL
        )
    }

    private func noContent(
        method: HTTPMethod,
        path: String,
        conversation: SpecialMediaConversationContext
    ) async throws -> SpecialMediaAcknowledgement {
        let response = try await send(APIRequest(
            method: method,
            path: path,
            expectedAccountID: conversation.messaging.accountID
        ))
        try SpecialMediaResponse.require(response, status: 204)
        return .noContent
    }

    private func stickerItems(
        path: String,
        limit: Int,
        conversation: SpecialMediaConversationContext
    ) async throws -> [StickerItem] {
        let response = try await send(APIRequest(
            method: .get,
            path: path,
            query: [URLQueryItem(name: "limit", value: String(limit))],
            expectedAccountID: conversation.messaging.accountID
        ))
        try SpecialMediaResponse.require(response, status: 200)
        return try SpecialMediaWireCodec.stickerItems(
            response.body,
            mediaBaseURL: mediaBaseURL,
            maximumCount: limit
        )
    }

    private func sendMessage<Body: Encodable & Sendable>(
        conversation: SpecialMediaConversationContext,
        clientMessageID: ClientMessageID,
        body: Body
    ) async throws -> Message {
        let response = try await send(try APIRequest.json(
            method: .post,
            path: "/messages/",
            body: body,
            expectedAccountID: conversation.messaging.accountID
        ))
        try SpecialMediaResponse.require(response, status: 200)
        let message = try LegacyMessageCodec.decodeReceipt(
            response.body,
            context: conversation.messaging,
            fallbackClientMessageID: clientMessageID,
            mediaBaseURL: mediaBaseURL
        )
        guard message.messageID != nil,
              message.sequence.map({ $0 >= 0 }) ?? true
        else {
            throw NexusError.decoding
        }
        return message
    }
}

private enum SpecialMediaInput {
    static func invalid(_ field: String, _ message: String) -> NexusError {
        .invalidInput(field: field, message: message)
    }

    static func requireAllowed(
        _ conversation: SpecialMediaConversationContext
    ) throws {
        guard conversation.allowsPlainSpecialMedia else {
            throw NexusError.forbidden
        }
    }

    static func uuid(_ value: String, field: String) throws -> String {
        guard value == value.trimmingCharacters(in: .whitespacesAndNewlines),
              UUID(uuidString: value) != nil
        else { throw invalid(field, "Некорректный идентификатор") }
        return value
    }

    static func gifQuery(_ value: String) throws -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              value.unicodeScalars.count <= SpecialMediaLimits.maximumGIFQueryScalars,
              isSafe(value)
        else { throw invalid("query", "Введите запрос длиной до 80 символов") }
        return value
    }

    static func gifLimit(_ value: Int) throws -> Int {
        guard (1...SpecialMediaLimits.maximumGIFPageSize).contains(value) else {
            throw invalid("limit", "Допустимый лимит: 1…20")
        }
        return value
    }

    static func gifPosition(_ value: String?) throws -> String? {
        try optionalCharacters(
            value,
            maximumCharacters: SpecialMediaLimits.maximumGIFPositionCharacters,
            field: "position"
        )
    }

    static func locale(_ value: String) throws -> String {
        let bytes = Array(value.utf8)
        let valid = bytes.count == 2
            ? bytes.allSatisfy(isLowercaseASCII)
            : bytes.count == 5
                && isLowercaseASCII(bytes[0])
                && isLowercaseASCII(bytes[1])
                && bytes[2] == 0x5F
                && isUppercaseASCII(bytes[3])
                && isUppercaseASCII(bytes[4])
        guard valid else { throw invalid("locale", "Некорректная локаль") }
        return value
    }

    static func country(_ value: String) throws -> String {
        let bytes = Array(value.utf8)
        guard bytes.count == 2, bytes.allSatisfy(isUppercaseASCII) else {
            throw invalid("country", "Некорректный код страны")
        }
        return value
    }

    static func selectionToken(_ value: String) throws -> String {
        guard !value.isEmpty,
              value.count <= SpecialMediaLimits.maximumSelectionTokenCharacters,
              isSafe(value)
        else { throw invalid("gif_token", "Некорректный GIF token") }
        return value
    }

    static func clientMessageID(_ value: ClientMessageID) throws -> String {
        let raw = value.rawValue
        guard !raw.isEmpty,
              raw.count <= SpecialMediaLimits.maximumClientMessageIDCharacters,
              isSafe(raw)
        else { throw invalid("client_temp_id", "Некорректный ID отправки") }
        return raw
    }

    static func hash(
        _ value: String?,
        requiresNonempty: Bool
    ) throws -> String? {
        guard let value else { return nil }
        guard value.count <= 128,
              (!requiresNonempty || !value.isEmpty),
              isSafe(value)
        else { throw invalid("hash", "Некорректный hash") }
        return value
    }

    static func etag(_ value: String?) throws -> String? {
        guard let value else { return nil }
        guard !value.isEmpty, value.count <= 512,
              !value.contains(","), value != "*", isSafe(value),
              value.hasPrefix("\"") || value.hasPrefix("W/\"")
        else { throw invalid("If-None-Match", "Некорректный ETag") }
        return value
    }

    static func optionalText(
        _ value: String?,
        maximumScalars: Int,
        field: String
    ) throws -> String? {
        guard let value else { return nil }
        guard value.unicodeScalars.count <= maximumScalars, isSafe(value) else {
            throw invalid(field, "Поле слишком длинное")
        }
        return value
    }

    static func optionalCharacters(
        _ value: String?,
        maximumCharacters: Int,
        field: String
    ) throws -> String? {
        guard let value else { return nil }
        guard value.count <= maximumCharacters, isSafe(value) else {
            throw invalid(field, "Поле слишком длинное")
        }
        return value
    }

    static func isSafe(_ value: String) -> Bool {
        !value.unicodeScalars.contains {
            CharacterSet.controlCharacters.contains($0)
        }
    }

    private static func isLowercaseASCII(_ byte: UInt8) -> Bool {
        (0x61...0x7A).contains(byte)
    }

    private static func isUppercaseASCII(_ byte: UInt8) -> Bool {
        (0x41...0x5A).contains(byte)
    }
}

private enum SpecialMediaResponse {
    static func require(_ response: HTTPResponse, status: Int) throws {
        guard response.statusCode == status else {
            throw response.mappedError()
        }
    }

    static func etag(_ response: HTTPResponse) -> String? {
        let values = response.headers.compactMap { key, value in
            key.caseInsensitiveCompare("ETag") == .orderedSame ? value : nil
        }
        guard values.count == 1 else { return nil }
        let value = values[0]
        guard !value.isEmpty, value.count <= 512,
              !value.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              })
        else { return nil }
        return value
    }
}

private enum SpecialMediaWireCodec {
    private static let maximumGIFResponseBytes = 1 * 1_024 * 1_024
    private static let maximumStickerResponseBytes = 8 * 1_024 * 1_024
    private static let maximumGIFItems = 40
    private static let maximumStickerPacks = 200
    private static let maximumStickersPerPack = 120
    private static let maximumSnapshotStickers = 12_000

    static func gifPage(
        _ data: Data,
        mediaBaseURL: URL,
        libraryOnly: Bool,
        validatesBrowsingIdentity: Bool
    ) throws -> GIFSearchPage {
        let wire: GIFPageWire = try decode(
            data,
            maximumBytes: maximumGIFResponseBytes
        )
        let wireResults = wire.results ?? []
        let results = try gifItems(
            wireResults,
            mediaBaseURL: mediaBaseURL,
            libraryOnly: libraryOnly,
            maximumCount: maximumGIFItems,
            skipsInvalidSearchItems: !libraryOnly
        )
        let attribution = try safe(
            wire.attribution ?? "GIFs",
            maximum: 256,
            allowsEmpty: false
        )
        let source = GIFSource(rawValue: try safe(
            wire.source ?? "none",
            maximum: 64,
            allowsEmpty: false
        ))
        let onlineProvider = GIFProvider(rawValue: try safe(
            wire.onlineProvider ?? "none",
            maximum: 64,
            allowsEmpty: false
        ))
        if validatesBrowsingIdentity {
            try validateGIFBrowsingIdentity(
                source: source,
                attribution: attribution,
                wires: wireResults
            )
        }
        let next = try optionalSafe(
            wire.nextPosition,
            maximum: SpecialMediaLimits.maximumGIFPositionCharacters
        )
        let reason = try optionalSafe(wire.unavailableReason, maximum: 1_024)
        return GIFSearchPage(
            configured: wire.configured,
            attribution: attribution,
            onlineConfigured: wire.onlineConfigured ?? false,
            videoPlaybackConfigured: wire.videoPlaybackConfigured ?? false,
            source: source,
            onlineProvider: onlineProvider,
            degraded: wire.degraded ?? false,
            results: results,
            nextPosition: next,
            unavailableReason: reason
        )
    }

    /// Search, trending and status all use the same backend response schema.
    /// Validate the server-owned page identity before any row is exposed: a
    /// stale attribution or a mixed KLIPY page would otherwise let the picker
    /// display one provider's branding over another provider's capability.
    ///
    /// Unknown additive source/provider values remain decodable. They are only
    /// rejected when they create a contradiction that is already meaningful
    /// to this client (for example KLIPY mixed with any non-KLIPY row).
    private static func validateGIFBrowsingIdentity(
        source: GIFSource,
        attribution: String,
        wires: [GIFItemWire]
    ) throws {
        let providers = try Set(wires.map { wire in
            try safe(
                wire.provider ?? GIFProvider.tenor.rawValue,
                maximum: 64,
                allowsEmpty: false
            ).lowercased()
        })

        if providers.contains(GIFProvider.klipy.rawValue),
           providers.contains(where: {
               $0 != GIFProvider.klipy.rawValue
           })
        {
            throw NexusError.decoding
        }

        let expectedProvider: GIFProvider?
        let expectedAttribution: String?
        switch source {
        case .klipy:
            expectedProvider = .klipy
            expectedAttribution = "Powered by KLIPY"
        case .nexus:
            expectedProvider = .nexus
            expectedAttribution = "Nexus GIFs"
        case .tenor:
            expectedProvider = .tenor
            expectedAttribution = "Powered by Tenor"
        case .none:
            guard wires.isEmpty else { throw NexusError.decoding }
            expectedProvider = nil
            expectedAttribution = nil
        default:
            // `mixed` and future source values do not have a single fixed
            // provider. Their known attribution still must not contradict the
            // providers present in the page.
            expectedProvider = nil
            expectedAttribution = nil
        }

        if let expectedProvider {
            guard providers.allSatisfy({
                $0 == expectedProvider.rawValue
            }) else { throw NexusError.decoding }
        }
        if let expectedAttribution {
            guard attribution == expectedAttribution else {
                throw NexusError.decoding
            }
            return
        }

        guard let attributedProvider = knownAttributionProvider(attribution)
        else { return }
        let knownProviders = providers.compactMap(knownProvider)
        guard knownProviders.allSatisfy({ $0 == attributedProvider }) else {
            throw NexusError.decoding
        }
    }

    private static func knownProvider(_ value: String) -> GIFProvider? {
        switch value {
        case GIFProvider.klipy.rawValue: .klipy
        case GIFProvider.nexus.rawValue: .nexus
        case GIFProvider.tenor.rawValue: .tenor
        default: nil
        }
    }

    private static func knownAttributionProvider(
        _ value: String
    ) -> GIFProvider? {
        switch value {
        case "Powered by KLIPY": .klipy
        case "Nexus GIFs": .nexus
        case "Powered by Tenor": .tenor
        default: nil
        }
    }

    static func gifItem(
        _ data: Data,
        mediaBaseURL: URL,
        libraryOnly: Bool
    ) throws -> GIFSearchItem {
        let wire: GIFItemWire = try decode(
            data,
            maximumBytes: maximumGIFResponseBytes
        )
        guard !libraryOnly || wire.provider?.lowercased() != "klipy" else {
            throw NexusError.decoding
        }
        return try gifItem(wire, mediaBaseURL: mediaBaseURL)
    }

    static func gifLibrarySnapshot(
        _ data: Data,
        mediaBaseURL: URL
    ) throws -> (snapshot: GIFLibrarySnapshot, notModified: Bool) {
        let wire: GIFSnapshotWire = try decode(
            data,
            maximumBytes: maximumGIFResponseBytes
        )
        let hash = try safe(wire.hash, maximum: 128, allowsEmpty: false)
        guard wire.revision >= 0 else { throw NexusError.decoding }
        let recent = try gifItems(
            wire.recent ?? [],
            mediaBaseURL: mediaBaseURL,
            libraryOnly: true,
            maximumCount: 100,
            skipsInvalidSearchItems: false
        )
        let favorites = try gifItems(
            wire.favorites ?? [],
            mediaBaseURL: mediaBaseURL,
            libraryOnly: true,
            maximumCount: 200,
            skipsInvalidSearchItems: false
        )
        return (
            GIFLibrarySnapshot(
                hash: hash,
                revision: wire.revision,
                recent: recent,
                favorites: favorites
            ),
            wire.notModified ?? false
        )
    }

    static func stickerPacks(
        _ data: Data,
        mediaBaseURL: URL
    ) throws -> [StickerPack] {
        let wires: [StickerPackWire] = try decode(
            data,
            maximumBytes: maximumStickerResponseBytes
        )
        guard wires.count <= maximumStickerPacks else {
            throw NexusError.decoding
        }
        return try wires.map {
            try stickerPack($0, mediaBaseURL: mediaBaseURL, requiresSync: false)
        }
    }

    static func stickerPackDetail(
        _ data: Data,
        mediaBaseURL: URL
    ) throws -> StickerPackDetail {
        let wire: StickerPackDetailWire = try decode(
            data,
            maximumBytes: maximumStickerResponseBytes
        )
        let stickers = try stickerItems(
            wire.stickers ?? [],
            mediaBaseURL: mediaBaseURL,
            maximumCount: maximumStickersPerPack
        )
        let pack = try stickerPack(
            wire.pack,
            mediaBaseURL: mediaBaseURL,
            requiresSync: true,
            overridingStickers: stickers
        )
        return StickerPackDetail(pack: pack, stickers: stickers)
    }

    static func stickerSearchPage(
        _ data: Data,
        mediaBaseURL: URL
    ) throws -> StickerSearchPage {
        let wire: StickerSearchWire = try decode(
            data,
            maximumBytes: maximumStickerResponseBytes
        )
        let items = try stickerItems(
            wire.items ?? [],
            mediaBaseURL: mediaBaseURL,
            maximumCount: SpecialMediaLimits.maximumStickerPageSize
        )
        let cursor = try optionalSafe(
            wire.nextCursor,
            maximum: SpecialMediaLimits.maximumStickerCursorCharacters
        )
        return StickerSearchPage(items: items, nextCursor: cursor)
    }

    static func stickerItems(
        _ data: Data,
        mediaBaseURL: URL,
        maximumCount: Int
    ) throws -> [StickerItem] {
        let wires: [StickerWire] = try decode(
            data,
            maximumBytes: maximumStickerResponseBytes
        )
        return try stickerItems(
            wires,
            mediaBaseURL: mediaBaseURL,
            maximumCount: maximumCount
        )
    }

    static func stickerSnapshot(
        _ data: Data,
        mediaBaseURL: URL
    ) throws -> (snapshot: StickerLibrarySnapshot, notModified: Bool) {
        let wire: StickerSnapshotWire = try decode(
            data,
            maximumBytes: maximumStickerResponseBytes
        )
        let hash = try safe(wire.hash, maximum: 128, allowsEmpty: false)
        guard wire.revision >= 0,
              (wire.packs?.count ?? 0) <= maximumStickerPacks,
              (wire.recent?.count ?? 0) <= 100,
              (wire.favorites?.count ?? 0) <= 200
        else { throw NexusError.decoding }
        var total = 0
        let packs = try (wire.packs ?? []).map { raw -> StickerPack in
            total += raw.stickers?.count ?? 0
            guard total <= maximumSnapshotStickers else {
                throw NexusError.decoding
            }
            return try stickerPack(
                raw,
                mediaBaseURL: mediaBaseURL,
                requiresSync: true
            )
        }
        let recent = try stickerItems(
            wire.recent ?? [],
            mediaBaseURL: mediaBaseURL,
            maximumCount: 100
        )
        let favorites = try stickerItems(
            wire.favorites ?? [],
            mediaBaseURL: mediaBaseURL,
            maximumCount: 200
        )
        return (
            StickerLibrarySnapshot(
                hash: hash,
                revision: wire.revision,
                packs: packs,
                recent: recent,
                favorites: favorites
            ),
            wire.notModified ?? false
        )
    }

    private static func gifItems(
        _ wires: [GIFItemWire],
        mediaBaseURL: URL,
        libraryOnly: Bool,
        maximumCount: Int,
        skipsInvalidSearchItems: Bool
    ) throws -> [GIFSearchItem] {
        guard wires.count <= maximumCount else { throw NexusError.decoding }
        var result: [GIFSearchItem] = []
        for wire in wires {
            let provider = wire.provider?.lowercased() ?? "tenor"
            if libraryOnly, provider == "klipy" { continue }
            do {
                result.append(try gifItem(wire, mediaBaseURL: mediaBaseURL))
            } catch {
                if !skipsInvalidSearchItems { throw NexusError.decoding }
            }
        }
        return result
    }

    private static func gifItem(
        _ wire: GIFItemWire,
        mediaBaseURL: URL
    ) throws -> GIFSearchItem {
        let provider = GIFProvider(rawValue: try safe(
            wire.provider ?? "tenor",
            maximum: 64,
            allowsEmpty: false
        ).lowercased())
        let providerID = try safe(
            wire.providerID,
            maximum: 512,
            allowsEmpty: false
        )
        let title = try safe(wire.title, maximum: 1_024, allowsEmpty: true)
        let token = try safe(
            wire.selectionToken,
            maximum: SpecialMediaLimits.maximumSelectionTokenCharacters,
            allowsEmpty: false
        )
        guard (1...16_384).contains(wire.width),
              (1...16_384).contains(wire.height),
              (wire.durationMs ?? 0) >= 0,
              (wire.sizeBytes ?? 0) >= 0
        else { throw NexusError.decoding }
        let preview: URL
        let playback: URL
        if provider == .klipy {
            preview = try KlipyMediaURLPolicy.resolve(wire.previewURL)
            playback = try KlipyMediaURLPolicy.resolve(wire.url)
            guard wire.libraryID == nil,
                  wire.isFavorite != true,
                  wire.documentID == nil,
                  wire.document == nil,
                  (wire.mimeType ?? "image/gif").lowercased() == "image/gif"
            else { throw NexusError.decoding }
        } else {
            // Legacy Tenor and future provider identifiers are accepted only
            // after their media has been localized onto a trusted Nexus URL.
            // The provider string itself is never a trust decision.
            preview = try OrdinaryMediaURLPolicy.resolve(
                wire.previewURL,
                relativeTo: mediaBaseURL
            )
            playback = try OrdinaryMediaURLPolicy.resolve(
                wire.url,
                relativeTo: mediaBaseURL
            )
        }
        let libraryID = try optionalUUID(wire.libraryID)
        let explicitDocumentID = try optionalUUID(wire.documentID)
        let document = try validatedDocument(
            wire.document,
            mediaBaseURL: mediaBaseURL
        )
        if let explicitDocumentID,
           let document,
           document.id != explicitDocumentID
        {
            throw NexusError.decoding
        }
        let documentID = explicitDocumentID ?? document?.id
        return GIFSearchItem(
            provider: provider,
            providerID: providerID,
            title: title,
            previewURL: preview,
            playbackURL: playback,
            selectionToken: token,
            width: wire.width,
            height: wire.height,
            libraryID: libraryID,
            isFavorite: wire.isFavorite ?? false,
            documentID: documentID,
            mimeType: try safe(
                wire.mimeType ?? "image/gif",
                maximum: 128,
                allowsEmpty: false
            ),
            durationMilliseconds: wire.durationMs ?? 0,
            sizeBytes: Int64(wire.sizeBytes ?? 0),
            document: document
        )
    }

    private static func stickerPack(
        _ wire: StickerPackWire,
        mediaBaseURL: URL,
        requiresSync: Bool,
        overridingStickers: [StickerItem]? = nil
    ) throws -> StickerPack {
        let id = try requiredUUID(wire.id)
        let title = try safe(wire.title, maximum: 512, allowsEmpty: false)
        guard (0...120).contains(wire.stickerCount ?? 0),
              (wire.position ?? 0) >= 0
        else { throw NexusError.decoding }
        if requiresSync {
            guard wire.shortName != nil, wire.slug != nil,
                  wire.revision != nil, wire.version != nil,
                  wire.contentHash != nil, wire.hash != nil,
                  (wire.revision ?? -1) >= 0,
                  (wire.version ?? -1) >= 0
            else { throw NexusError.decoding }
        }
        let stickers: [StickerItem]
        if let overridingStickers {
            stickers = overridingStickers
        } else {
            stickers = try stickerItems(
                wire.stickers ?? [],
                mediaBaseURL: mediaBaseURL,
                maximumCount: maximumStickersPerPack
            )
        }
        guard stickers.allSatisfy({ $0.packID == id }) else {
            throw NexusError.decoding
        }
        let coverURL = wire.coverURL.flatMap {
            try? OrdinaryMediaURLPolicy.resolve($0, relativeTo: mediaBaseURL)
        }
        return StickerPack(
            id: id,
            title: title,
            detail: try optionalSafe(wire.description, maximum: 2_048),
            coverURL: coverURL,
            authorID: try optionalUUID(wire.authorID),
            isOfficial: wire.isOfficial,
            status: try safe(
                wire.status ?? "published",
                maximum: 64,
                allowsEmpty: false
            ),
            visibility: try safe(
                wire.visibility ?? "public",
                maximum: 64,
                allowsEmpty: false
            ),
            stickerCount: wire.stickerCount ?? 0,
            isInstalled: wire.isInstalled ?? false,
            createdAt: wire.createdAt,
            updatedAt: wire.updatedAt,
            shortName: try optionalSafe(wire.shortName, maximum: 256),
            slug: try optionalSafe(wire.slug, maximum: 256),
            revision: wire.revision,
            version: wire.version,
            contentHash: try optionalSafe(wire.contentHash, maximum: 128),
            hash: try optionalSafe(wire.hash, maximum: 128),
            position: wire.position ?? 0,
            stickers: stickers
        )
    }

    private static func stickerItems(
        _ wires: [StickerWire],
        mediaBaseURL: URL,
        maximumCount: Int
    ) throws -> [StickerItem] {
        guard wires.count <= maximumCount else { throw NexusError.decoding }
        return try wires.map { wire in
            let id = try requiredUUID(wire.id)
            let packID = try requiredUUID(wire.packID)
            guard wire.width.map({ (1...16_384).contains($0) }) ?? true,
                  wire.height.map({ (1...16_384).contains($0) }) ?? true,
                  (wire.sortOrder ?? 0) >= 0,
                  (wire.keywords?.count ?? 0) <= 64
            else { throw NexusError.decoding }
            let keywords = try (wire.keywords ?? []).map {
                try safe($0, maximum: 128, allowsEmpty: false)
            }
            let explicitDocumentID = try optionalUUID(wire.documentID)
            let document = try validatedDocument(
                wire.document,
                mediaBaseURL: mediaBaseURL
            )
            if let explicitDocumentID,
               let document,
               document.id != explicitDocumentID
            {
                throw NexusError.decoding
            }
            let documentID = explicitDocumentID ?? document?.id
            return StickerItem(
                id: id,
                packID: packID,
                emoji: try optionalSafe(wire.emoji, maximum: 64),
                imageURL: try OrdinaryMediaURLPolicy.resolve(
                    wire.imageURL,
                    relativeTo: mediaBaseURL
                ),
                mimeType: try safe(
                    wire.mimeType ?? "image/webp",
                    maximum: 128,
                    allowsEmpty: false
                ),
                width: wire.width,
                height: wire.height,
                isAnimated: wire.isAnimated ?? false,
                sortOrder: wire.sortOrder ?? 0,
                keywords: keywords,
                isFavorite: wire.isFavorite ?? false,
                documentID: documentID,
                format: try safe(
                    wire.format ?? "static",
                    maximum: 64,
                    allowsEmpty: false
                ),
                document: document
            )
        }
    }

    private static func validatedDocument(
        _ document: MediaDocument?,
        mediaBaseURL: URL
    ) throws -> MediaDocument? {
        guard let document else { return nil }
        let encoded: Data
        do { encoded = try NexusJSON.encoder().encode(document) }
        catch { throw NexusError.decoding }
        return try MediaDocumentWireCodec.decode(
            encoded,
            relativeTo: mediaBaseURL
        )
    }

    private static func requiredUUID(_ value: String) throws -> String {
        guard UUID(uuidString: value) != nil else { throw NexusError.decoding }
        return value
    }

    private static func optionalUUID(_ value: String?) throws -> String? {
        guard let value else { return nil }
        return try requiredUUID(value)
    }

    private static func safe(
        _ value: String,
        maximum: Int,
        allowsEmpty: Bool
    ) throws -> String {
        guard value.count <= maximum,
              (allowsEmpty || !value.isEmpty),
              !value.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              })
        else { throw NexusError.decoding }
        return value
    }

    private static func optionalSafe(
        _ value: String?,
        maximum: Int
    ) throws -> String? {
        guard let value else { return nil }
        return try safe(value, maximum: maximum, allowsEmpty: true)
    }

    private static func decode<Value: Decodable>(
        _ data: Data,
        maximumBytes: Int
    ) throws -> Value {
        guard !data.isEmpty, data.count <= maximumBytes else {
            throw NexusError.decoding
        }
        do {
            let decoder = NexusJSON.decoder()
            // Every wire model below names its backend keys explicitly. This
            // avoids acronym ambiguity such as `provider_id` -> `providerId`
            // versus Swift's `providerID`.
            decoder.keyDecodingStrategy = .useDefaultKeys
            return try decoder.decode(Value.self, from: data)
        }
        catch { throw NexusError.decoding }
    }

    private struct GIFPageWire: Decodable {
        let configured: Bool
        let attribution: String?
        let onlineConfigured: Bool?
        let videoPlaybackConfigured: Bool?
        let source: String?
        let onlineProvider: String?
        let degraded: Bool?
        let results: [GIFItemWire]?
        let nextPosition: String?
        let unavailableReason: String?

        enum CodingKeys: String, CodingKey {
            case configured
            case attribution
            case onlineConfigured = "online_configured"
            case videoPlaybackConfigured = "video_playback_configured"
            case source
            case onlineProvider = "online_provider"
            case degraded
            case results
            case nextPosition = "next_position"
            case unavailableReason = "unavailable_reason"
        }
    }

    private struct GIFSnapshotWire: Decodable {
        let notModified: Bool?
        let hash: String
        let revision: Int
        let recent: [GIFItemWire]?
        let favorites: [GIFItemWire]?

        enum CodingKeys: String, CodingKey {
            case notModified = "not_modified"
            case hash
            case revision
            case recent
            case favorites
        }
    }

    private struct GIFItemWire: Decodable {
        let provider: String?
        let providerID: String
        let title: String
        let previewURL: String
        let url: String
        let width: Int
        let height: Int
        let selectionToken: String
        let libraryID: String?
        let isFavorite: Bool?
        let documentID: String?
        let mimeType: String?
        let durationMs: Int?
        let sizeBytes: Int?
        let document: MediaDocument?

        enum CodingKeys: String, CodingKey {
            case provider
            case providerID = "provider_id"
            case title
            case previewURL = "preview_url"
            case url
            case width
            case height
            case selectionToken = "selection_token"
            case libraryID = "library_id"
            case isFavorite = "is_favorite"
            case documentID = "document_id"
            case mimeType = "mime_type"
            case durationMs = "duration_ms"
            case sizeBytes = "size_bytes"
            case document
        }
    }

    private struct StickerSnapshotWire: Decodable {
        let notModified: Bool?
        let hash: String
        let revision: Int
        let packs: [StickerPackWire]?
        let recent: [StickerWire]?
        let favorites: [StickerWire]?

        enum CodingKeys: String, CodingKey {
            case notModified = "not_modified"
            case hash
            case revision
            case packs
            case recent
            case favorites
        }
    }

    private struct StickerSearchWire: Decodable {
        let items: [StickerWire]?
        let nextCursor: String?

        enum CodingKeys: String, CodingKey {
            case items
            case nextCursor = "next_cursor"
        }
    }

    private struct StickerPackDetailWire: Decodable {
        let pack: StickerPackWire
        let stickers: [StickerWire]?

        enum CodingKeys: String, CodingKey {
            case pack
            case stickers
        }
    }

    private struct StickerPackWire: Decodable {
        let id: String
        let title: String
        let description: String?
        let coverURL: String?
        let authorID: String?
        let isOfficial: Bool
        let status: String?
        let visibility: String?
        let stickerCount: Int?
        let isInstalled: Bool?
        let createdAt: Date?
        let updatedAt: Date?
        let shortName: String?
        let slug: String?
        let revision: Int?
        let version: Int?
        let contentHash: String?
        let hash: String?
        let position: Int?
        let stickers: [StickerWire]?

        enum CodingKeys: String, CodingKey {
            case id
            case title
            case description
            case coverURL = "cover_url"
            case authorID = "author_id"
            case isOfficial = "is_official"
            case status
            case visibility
            case stickerCount = "sticker_count"
            case isInstalled = "is_installed"
            case createdAt = "created_at"
            case updatedAt = "updated_at"
            case shortName = "short_name"
            case slug
            case revision
            case version
            case contentHash = "content_hash"
            case hash
            case position
            case stickers
        }
    }

    private struct StickerWire: Decodable {
        let id: String
        let packID: String
        let emoji: String?
        let imageURL: String
        let mimeType: String?
        let width: Int?
        let height: Int?
        let isAnimated: Bool?
        let sortOrder: Int?
        let keywords: [String]?
        let isFavorite: Bool?
        let documentID: String?
        let format: String?
        let document: MediaDocument?

        enum CodingKeys: String, CodingKey {
            case id
            case packID = "pack_id"
            case emoji
            case imageURL = "image_url"
            case mimeType = "mime_type"
            case width
            case height
            case isAnimated = "is_animated"
            case sortOrder = "sort_order"
            case keywords
            case isFavorite = "is_favorite"
            case documentID = "document_id"
            case format
            case document
        }
    }
}
