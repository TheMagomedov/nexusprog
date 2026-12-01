import Foundation
import NexusCore
import NexusDomain
import NexusNetworking
import NexusPersistence

public protocol ChatListRepository: Sendable {
    func cachedChats(
        accountID: AccountID,
        scope: ChatListScope,
        limit: Int
    ) async throws -> [ChatSummary]

    func refreshChats(
        accountID: AccountID,
        scope: ChatListScope,
        limit: Int
    ) async throws -> [ChatSummary]

    /// Exact local-only lookup used by cold-launch navigation restoration.
    /// Implementations must never issue a network request from this method.
    func cachedChat(
        accountID: AccountID,
        chatID: ChatID
    ) async throws -> ChatSummary?

    func apply(
        _ mutation: ChatListMutation,
        to chat: ChatSummary
    ) async throws -> ChatSummary
}

public extension ChatListRepository {
    func cachedChat(
        accountID: AccountID,
        chatID: ChatID
    ) async throws -> ChatSummary? {
        for scope in [ChatListScope.inbox, .archive] {
            let values = try await cachedChats(
                accountID: accountID,
                scope: scope,
                limit: 1_000
            )
            if let match = values.first(where: {
                $0.accountID == accountID && $0.chatID == chatID
            }) {
                return match
            }
        }
        return nil
    }
}

public protocol ChatListRemoteSource: Sendable {
    func fetchChats(
        accountID: AccountID,
        limit: Int
    ) async throws -> [ChatSummary]

    func apply(
        _ mutation: ChatListMutation,
        to chat: ChatSummary
    ) async throws -> ChatSummary
}

/// Reads the local cache independently from the network so a presentation
/// store can publish cached rows before awaiting refresh. A successful remote
/// read is written to the existing account-scoped ChatCache before it is
/// returned to the caller.
public actor OfflineFirstChatListRepository: ChatListRepository {
    private let cache: any ChatCache
    private let remote: any ChatListRemoteSource

    public init(
        cache: any ChatCache,
        remote: any ChatListRemoteSource
    ) {
        self.cache = cache
        self.remote = remote
    }

    public func cachedChats(
        accountID: AccountID,
        scope: ChatListScope,
        limit: Int
    ) async throws -> [ChatSummary] {
        let cached = try await cache.chats(
            accountID: accountID,
            archived: scope.isArchived,
            limit: limit
        )
        return ChatListOrdering.canonicalized(
            cached,
            accountID: accountID,
            scope: scope,
            limit: limit
        )
    }

    public func refreshChats(
        accountID: AccountID,
        scope: ChatListScope,
        limit: Int
    ) async throws -> [ChatSummary] {
        try Task.checkCancellation()
        let received = try await remote.fetchChats(
            accountID: accountID,
            limit: limit
        )
        try Task.checkCancellation()

        // The verified legacy endpoint is unpaginated and returns the complete
        // inbox/archive projection for this account. Replace it atomically so
        // chats hidden/deleted on another device cannot survive as stale rows.
        let accepted = ChatListOrdering.accountSnapshot(
            received,
            accountID: accountID
        )
        try await cache.replaceChats(accepted, accountID: accountID)
        try Task.checkCancellation()

        return ChatListOrdering.canonicalized(
            accepted,
            accountID: accountID,
            scope: scope,
            limit: limit
        )
    }

    public func cachedChat(
        accountID: AccountID,
        chatID: ChatID
    ) async throws -> ChatSummary? {
        guard !accountID.isEmpty, !chatID.isEmpty else { return nil }
        guard let value = try await cache.chat(
            accountID: accountID,
            chatID: chatID
        ), value.accountID == accountID, value.chatID == chatID
        else { return nil }
        return value
    }

    public func apply(
        _ mutation: ChatListMutation,
        to chat: ChatSummary
    ) async throws -> ChatSummary {
        let updated = try await remote.apply(mutation, to: chat)
        try Task.checkCancellation()
        try await cache.upsert([updated])
        return updated
    }
}

/// Adapter derived from the legacy chat list and mutation contracts. Mutations
/// are deliberately not retried by the HTTP client: the store owns optimistic
/// rollback and a user may explicitly repeat a failed action.
public actor HTTPChatListRemoteSource: ChatListRemoteSource {
    private let client: any NexusHTTPClient
    private let decoder: ChatListWireDecoder

    public init(
        client: any NexusHTTPClient,
        mediaBaseURL: URL? = nil
    ) {
        self.client = client
        decoder = ChatListWireDecoder(mediaBaseURL: mediaBaseURL)
    }

    public func fetchChats(
        accountID: AccountID,
        limit: Int
    ) async throws -> [ChatSummary] {
        _ = limit
        let response = try await client.send(
            APIRequest(
                method: .get,
                path: "/chats/",
                expectedAccountID: accountID,
                requiresCurrentCredentialOnResponse: true
            )
        )
        try response.requireSuccess()
        try Task.checkCancellation()
        return try decoder.decode(response.body, accountID: accountID)
    }

    public func apply(
        _ mutation: ChatListMutation,
        to chat: ChatSummary
    ) async throws -> ChatSummary {
        let id = try Self.chatPathSegment(chat.chatID.rawValue)
        let request: APIRequest
        var updated = chat
        switch mutation {
        case .archive:
            updated.isArchived.toggle()
            request = try .json(
                method: .patch,
                path: "/chats/\(id)",
                body: ["is_archived": updated.isArchived],
                expectedAccountID: chat.accountID
            )
        case .pin:
            updated.isPinned.toggle()
            request = try .json(
                method: .patch,
                path: "/chats/\(id)",
                body: ["is_pinned": updated.isPinned],
                expectedAccountID: chat.accountID
            )
        case .mute:
            updated.isMuted.toggle()
            request = try .json(
                method: .patch,
                path: "/chats/\(id)/notifications",
                body: ["muted": updated.isMuted],
                expectedAccountID: chat.accountID
            )
        case .unread:
            if chat.unreadCount > 0 {
                updated.unreadCount = 0
                request = try .json(
                    method: .post,
                    path: "/chats/\(id)/read",
                    body: EmptyMutationBody(),
                    headers: [
                        "Idempotency-Key": UUID().uuidString.lowercased(),
                    ],
                    expectedAccountID: chat.accountID
                )
            } else {
                updated.unreadCount = 1
                request = try .json(
                    method: .post,
                    path: "/chats/\(id)/unread",
                    body: EmptyMutationBody(),
                    expectedAccountID: chat.accountID
                )
            }
        }
        let response = try await client.send(request)
        try response.requireSuccess()
        try Task.checkCancellation()
        return updated
    }

    private static func chatPathSegment(_ value: String) throws -> String {
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean == value, clean.utf8.count <= 512,
              !clean.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              })
        else {
            throw NexusError.invalidInput(
                field: "chat_id",
                message: "Некорректный идентификатор чата"
            )
        }
        let allowed = CharacterSet.alphanumerics.union(
            CharacterSet(charactersIn: "-._~")
        )
        guard let encoded = clean.addingPercentEncoding(
            withAllowedCharacters: allowed
        ), !encoded.isEmpty else {
            throw NexusError.invalidInput(
                field: "chat_id",
                message: "Некорректный идентификатор чата"
            )
        }
        return encoded
    }
}

private struct EmptyMutationBody: Encodable, Sendable {}

public struct ChatListWireDecoder: Sendable {
    let mediaBaseURL: URL?

    public init(mediaBaseURL: URL? = nil) {
        self.mediaBaseURL = mediaBaseURL
    }

    public func decode(
        _ data: Data,
        accountID: AccountID
    ) throws -> [ChatSummary] {
        try decode(data, accountID: accountID, forForwarding: false)
    }

    /// The recipient picker requires the server's display name and explicit group membership.
    public func decodeForwardCandidates(_ data: Data, accountID: AccountID) throws -> [ChatSummary] {
        try decode(data, accountID: accountID, forForwarding: true)
    }

    private func decode(_ data: Data, accountID: AccountID, forForwarding: Bool) throws -> [ChatSummary] {
        let root: Any
        do {
            root = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw NexusError.decoding
        }
        guard let rawItems = extractItems(root) else {
            throw NexusError.decoding
        }

        var chats: [ChatSummary] = []
        chats.reserveCapacity(rawItems.count)
        var serverIDs = Set<UUID>()
        for item in rawItems {
            guard let object = item as? [String: Any],
                  let decoded = chat(from: object, accountID: accountID)
            else {
                // `/chats/` is an authoritative, complete snapshot. Silently
                // dropping one malformed row could therefore delete that chat
                // from the durable cache during atomic replacement.
                throw NexusError.decoding
            }
            // The independent client uses the server UUID itself as ChatID.
            // Two spellings in an authoritative list cannot identify separate chats.
            if let uuid = UUID(uuidString: decoded.chatID.rawValue) {
                guard let raw = object["id"] as? String,
                      raw == decoded.chatID.rawValue,
                      serverIDs.insert(uuid).inserted else {
                    throw NexusError.decoding
                }
            }
            if forForwarding {
                let name = firstValue(object, keys: ["title", "name"]) as? String
                guard UUID(uuidString: decoded.chatID.rawValue) != nil,
                      let name, string(name) == decoded.title, name.count <= 256,
                      !boolean(firstValue(object, keys: ["is_hidden", "isHidden"])),
                      !boolean(firstValue(object, keys: ["is_e2ee", "isE2EE"])),
                      ![ChatKind.group, .channel].contains(decoded.kind) ||
                        firstValue(object, keys: ["my_role", "myRole", "role"]) is String
                else { continue }
            }
            chats.append(decoded)
        }
        return chats
    }

    /// Decodes only rows explicitly marked hidden by the verified legacy
    /// `GET /chats/?include_hidden=true` response. Missing flags are treated
    /// as visible; the client never infers hidden state from list position.
    public func decodeHidden(
        _ data: Data,
        accountID: AccountID,
        limit: Int = 1_000
    ) throws -> [ChatSummary] {
        let root: Any
        do {
            root = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw NexusError.decoding
        }
        guard let rawItems = extractItems(root) else {
            throw NexusError.decoding
        }
        let bounded = max(1, min(limit, 1_000))
        let hiddenObjects = rawItems.prefix(bounded).compactMap {
            item -> [String: Any]? in
            guard let object = item as? [String: Any],
                  boolean(firstValue(
                      object,
                      keys: ["is_hidden", "isHidden"]
                  ))
            else { return nil }
            return object
        }
        let chats = hiddenObjects.compactMap {
            chat(from: $0, accountID: accountID)
        }
        if !hiddenObjects.isEmpty, chats.isEmpty {
            throw NexusError.decoding
        }
        return chats
    }

    /// Decodes a single chat returned by create/by-user/detail endpoints while
    /// sharing the same conservative field mapping as the list. Wrapper keys
    /// are bounded so an unrelated object can never be fabricated as a chat.
    public func decodeSingle(
        _ data: Data,
        accountID: AccountID
    ) throws -> ChatSummary {
        let root: Any
        do {
            root = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw NexusError.decoding
        }
        guard let object = extractSingle(root),
              let value = chat(from: object, accountID: accountID)
        else { throw NexusError.decoding }
        return value
    }

    private func extractSingle(
        _ value: Any,
        depth: Int = 0
    ) -> [String: Any]? {
        guard depth < 5, let object = value as? [String: Any] else {
            return nil
        }
        if object["id"] != nil { return object }
        for key in ["chat", "data", "result"] {
            if let nested = object[key],
               let found = extractSingle(nested, depth: depth + 1)
            {
                return found
            }
        }
        return nil
    }

    private func extractItems(_ value: Any, depth: Int = 0) -> [Any]? {
        guard depth < 5 else { return nil }
        if let items = value as? [Any] { return items }
        guard let object = value as? [String: Any] else { return nil }
        for key in ["chats", "items", "results"] {
            if let items = object[key] as? [Any] { return items }
        }
        if let nested = object["data"] {
            return extractItems(nested, depth: depth + 1)
        }
        return nil
    }

    private func chat(
        from object: [String: Any],
        accountID: AccountID
    ) -> ChatSummary? {
        guard let rawID = string(object["id"]), !rawID.isEmpty else {
            return nil
        }

        let lastMessage = dictionary(
            firstValue(object, keys: ["last_message", "lastMessage"])
        )
        let title = firstString(
            object,
            keys: ["title", "name"]
        ) ?? "Чат"
        let subtitle = messagePreview(
            firstValue(object, keys: ["last_message", "lastMessage"])
        ) ?? firstString(
            object,
            keys: [
                "last_message_text", "lastMessageText", "last_text",
                "lastText", "last_content",
            ]
        )
        let lastMessageAt = date(
            firstValue(
                lastMessage ?? [:],
                keys: ["created_at", "timestamp", "sent_at", "createdAt"]
            ) ?? firstValue(
                object,
                keys: [
                    "last_message_at", "last_message_time", "lastMessageTime",
                    "updated_at", "updatedAt",
                ]
            )
        )

        return ChatSummary(
            accountID: accountID,
            chatID: ChatID(rawID),
            kind: kind(firstString(object, keys: ["type", "kind"])),
            title: title,
            avatarURL: url(
                firstString(object, keys: ["avatar_url", "avatarUrl"])
            ),
            subtitle: subtitle,
            lastMessageAt: lastMessageAt,
            unreadCount: integer(
                firstValue(object, keys: ["unread_count", "unread"])
            ),
            mentionCount: integer(
                firstValue(object, keys: ["mention_count", "mentions"])
            ),
            isMuted: boolean(
                firstValue(object, keys: ["is_muted", "isMuted"])
            ),
            isArchived: boolean(
                firstValue(object, keys: ["is_archived", "isArchived"])
            ),
            isPinned: boolean(
                firstValue(object, keys: ["is_pinned", "isPinned"])
            ),
            isOnline: boolean(
                firstValue(object, keys: ["is_online", "isOnline", "online"])
            ),
            role: role(
                firstString(object, keys: ["my_role", "myRole", "role"])
            ),
            version: Int64(
                integer(
                    firstValue(
                        object,
                        keys: ["version", "revision", "update_version"]
                    )
                )
            )
        )
    }

    private func messagePreview(_ value: Any?) -> String? {
        if let direct = string(value), !direct.isEmpty { return direct }
        guard let object = dictionary(value) else { return nil }
        if let text = firstString(
            object,
            keys: ["text", "content", "body", "message", "caption"]
        ) {
            return text
        }
        for key in ["attachments", "attachment", "files", "media"] {
            if object[key] is [Any] || object[key] is [String: Any] {
                return "Вложение"
            }
        }
        return nil
    }

    private func kind(_ value: String?) -> ChatKind {
        switch value?.lowercased() {
        case "personal", "private", "direct": .personal
        case "secret", "secret_chat", "closed", "closed_chat": .secret
        case "group", "supergroup": .group
        case "channel": .channel
        case "saved", "saved_messages", "favorites": .saved
        default: .unknown
        }
    }

    private func role(_ value: String?) -> ChatRole {
        switch value?.lowercased() {
        case "owner", "creator": .owner
        case "admin", "administrator": .admin
        case "subscriber": .subscriber
        case "member", nil: .member
        default: .unknown
        }
    }

    private func firstValue(
        _ object: [String: Any],
        keys: [String]
    ) -> Any? {
        for key in keys where object[key] != nil && !(object[key] is NSNull) {
            return object[key]
        }
        return nil
    }

    private func firstString(
        _ object: [String: Any],
        keys: [String]
    ) -> String? {
        string(firstValue(object, keys: keys))
    }

    private func string(_ value: Any?) -> String? {
        guard let value, !(value is NSNull) else { return nil }
        let result: String
        if let value = value as? String {
            result = value
        } else if let value = value as? NSNumber {
            result = value.stringValue
        } else {
            return nil
        }
        let trimmed = result.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || trimmed == "null" ? nil : trimmed
    }

    private func dictionary(_ value: Any?) -> [String: Any]? {
        value as? [String: Any]
    }

    private func boolean(_ value: Any?) -> Bool {
        if let value = value as? Bool { return value }
        if let value = value as? NSNumber { return value.intValue != 0 }
        switch string(value)?.lowercased() {
        case "true", "1", "yes": return true
        default: return false
        }
    }

    private func integer(_ value: Any?) -> Int {
        if let value = value as? Int { return max(0, value) }
        if let value = value as? NSNumber {
            return max(0, value.intValue)
        }
        return max(0, Int(string(value) ?? "") ?? 0)
    }

    private func date(_ value: Any?) -> Date? {
        if let seconds = value as? NSNumber {
            let raw = seconds.doubleValue
            let normalized = raw > 10_000_000_000 ? raw / 1_000 : raw
            return Date(timeIntervalSince1970: normalized)
        }
        guard let value = string(value) else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [
            .withInternetDateTime, .withFractionalSeconds,
        ]
        if let parsed = fractional.date(from: value) { return parsed }
        return ISO8601DateFormatter().date(from: value)
    }

    private func url(_ value: String?) -> URL? {
        guard let value else { return nil }
        if value.hasPrefix("//") { return URL(string: "https:\(value)") }
        if var components = URLComponents(string: value),
           let scheme = components.scheme?.lowercased(),
           scheme == "http" || scheme == "https"
        {
            if scheme == "http" { components.scheme = "https" }
            return components.url
        }
        guard let mediaBaseURL else { return nil }
        guard var origin = URLComponents(
            url: mediaBaseURL,
            resolvingAgainstBaseURL: false
        ), origin.scheme != nil, origin.host != nil else { return nil }
        origin.path = ""
        origin.query = nil
        origin.fragment = nil
        guard let originURL = origin.url else { return nil }
        let path = value.hasPrefix("/") ? value : "/\(value)"
        return URL(string: path, relativeTo: originURL)?.absoluteURL
    }
}
