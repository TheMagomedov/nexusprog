import Foundation
import NexusCore
import NexusDomain
import NexusNetworking

public enum GlobalSearchContractError: LocalizedError, Equatable, Sendable {
    case invalidQuery
    case invalidFilters
    case unsupportedFilters
    case malformedResponse

    public var errorDescription: String? {
        switch self {
        case .invalidQuery:
            "Введите не менее двух символов"
        case .invalidFilters:
            "Некорректный период поиска"
        case .unsupportedFilters:
            "Эти фильтры поиска недоступны"
        case .malformedResponse:
            "Сервер вернул некорректные результаты поиска"
        }
    }
}

public struct GlobalSearchMessageResult: Identifiable, Equatable, Sendable {
    public let messageID: String
    public let chatID: String
    public let title: String
    public let preview: String

    public var id: String { messageID }

    public init(
        messageID: String,
        chatID: String,
        title: String,
        preview: String = ""
    ) {
        self.messageID = messageID
        self.chatID = chatID
        self.title = title
        self.preview = preview
    }

    public var selection: GlobalSearchSelection {
        .message(chatID: chatID, messageID: messageID)
    }
}

public struct GlobalSearchChatResult: Identifiable, Equatable, Sendable {
    public let chatID: String
    public let kind: ChatKind
    public let title: String
    public let preview: String

    public var id: String { "\(kind.rawValue):\(chatID)" }

    public init(
        chatID: String,
        kind: ChatKind,
        title: String,
        preview: String = ""
    ) {
        self.chatID = chatID
        self.kind = kind
        self.title = title
        self.preview = preview
    }

    public var selection: GlobalSearchSelection {
        .chat(chatID: chatID, kind: kind)
    }
}

public struct GlobalSearchUserResult: Identifiable, Equatable, Sendable {
    public let userID: String
    public let displayName: String
    public let username: String
    public let avatarURL: URL?

    public var id: String { userID }

    public init(
        userID: String,
        displayName: String,
        username: String = "",
        avatarURL: URL? = nil
    ) {
        self.userID = userID
        self.displayName = displayName
        self.username = username
        self.avatarURL = avatarURL
    }

    public var selection: GlobalSearchSelection { .user(userID: userID) }
}

public struct GlobalSearchResults: Equatable, Sendable {
    public let messages: [GlobalSearchMessageResult]
    public let groups: [GlobalSearchChatResult]
    public let channels: [GlobalSearchChatResult]
    public let users: [GlobalSearchUserResult]

    public init(
        messages: [GlobalSearchMessageResult] = [],
        groups: [GlobalSearchChatResult] = [],
        channels: [GlobalSearchChatResult] = [],
        users: [GlobalSearchUserResult] = []
    ) {
        self.messages = messages
        self.groups = groups
        self.channels = channels
        self.users = users
    }

    public static let empty = GlobalSearchResults()

    public var isEmpty: Bool {
        messages.isEmpty && groups.isEmpty && channels.isEmpty && users.isEmpty
    }

    public var count: Int {
        messages.count + groups.count + channels.count + users.count
    }
}

/// A search row carries only server identifiers. The app shell must resolve
/// the corresponding chat from a fresh authenticated chat-list read before it
/// can enter Messaging; a search payload is never promoted to `ChatSummary`.
public enum GlobalSearchSelection: Equatable, Hashable, Sendable {
    case message(chatID: String, messageID: String)
    case chat(chatID: String, kind: ChatKind)
    case user(userID: String)
}

/// Verified by handoff 0061 `app/api/search.py`. Files includes all ordinary
/// attachments, including photos/video; this endpoint has no chat_id filter.
public struct GlobalSearchFilters: Equatable, Hashable, Sendable {
    public enum Content: String, Sendable {
        case all, messages, files, links
    }

    public var content: Content
    public var dateFrom: Date?
    public var dateTo: Date?

    public init(content: Content = .all, dateFrom: Date? = nil, dateTo: Date? = nil) {
        self.content = content
        self.dateFrom = dateFrom
        self.dateTo = dateTo
    }

    public static let all = Self()
    public var isMessageOnly: Bool { content != .all || dateFrom != nil || dateTo != nil }

    func validate() throws {
        guard [dateFrom, dateTo].compactMap({ $0 }).allSatisfy({
            $0.timeIntervalSince1970.isFinite
        }) else { throw GlobalSearchContractError.invalidFilters }
        if let dateFrom, let dateTo, dateFrom > dateTo {
            throw GlobalSearchContractError.invalidFilters
        }
    }
}

public protocol GlobalSearchRemoteSource: Sendable {
    var supportsAdvancedFilters: Bool { get }

    func search(
        query: String,
        accountID: AccountID,
        limit: Int
    ) async throws -> GlobalSearchResults

    func search(
        query: String,
        accountID: AccountID,
        limit: Int,
        filters: GlobalSearchFilters
    ) async throws -> GlobalSearchResults
}

public extension GlobalSearchRemoteSource {
    var supportsAdvancedFilters: Bool { false }

    func search(
        query: String,
        accountID: AccountID,
        limit: Int,
        filters: GlobalSearchFilters
    ) async throws -> GlobalSearchResults {
        // Existing adapters stay source-compatible, but may not silently return
        // unfiltered results under a Files/Links label.
        guard filters == .all else { throw GlobalSearchContractError.unsupportedFilters }
        return try await search(query: query, accountID: accountID, limit: limit)
    }
}

public protocol GlobalUserSearchRemoteSource: Sendable {
    func searchUsers(
        query: String,
        accountID: AccountID,
        currentUserID: String,
        limit: Int
    ) async throws -> [GlobalSearchUserResult]
}

/// Exact authenticated `GET /search` adapter, including verified message filters.
public actor LiveGlobalSearchRemoteSource: GlobalSearchRemoteSource {
    /// `GET /search` publishes an inclusive `1...100` limit in the current
    /// OpenAPI contract.
    public static let maximumLimit = 100
    public nonisolated var supportsAdvancedFilters: Bool { true }

    private let client: any NexusHTTPClient
    private let decoder: GlobalSearchWireDecoder

    public init(
        client: any NexusHTTPClient,
        mediaBaseURL: URL? = nil
    ) {
        self.client = client
        decoder = GlobalSearchWireDecoder(mediaBaseURL: mediaBaseURL)
    }

    public func search(
        query: String,
        accountID: AccountID,
        limit: Int = 10
    ) async throws -> GlobalSearchResults {
        try await search(query: query, accountID: accountID, limit: limit, filters: .all)
    }

    public func search(
        query: String,
        accountID: AccountID,
        limit: Int = 10,
        filters: GlobalSearchFilters
    ) async throws -> GlobalSearchResults {
        try filters.validate()
        let clean = try GlobalSearchInput.validated(
            query,
            maximumCharacters: 200
        )
        let boundedLimit = max(1, min(limit, Self.maximumLimit))
        var queryItems = [
            URLQueryItem(name: "q", value: clean),
            URLQueryItem(name: "type", value: filters.content == .all && filters.isMessageOnly
                ? "messages" : filters.content.rawValue),
            URLQueryItem(name: "only_files", value: filters.content == .files ? "true" : "false"),
            URLQueryItem(name: "only_links", value: filters.content == .links ? "true" : "false"),
            URLQueryItem(name: "limit", value: String(boundedLimit)),
        ]
        if let date = filters.dateFrom {
            queryItems.append(URLQueryItem(name: "date_from", value: date.ISO8601Format()))
        }
        if let date = filters.dateTo {
            queryItems.append(URLQueryItem(name: "date_to", value: date.ISO8601Format()))
        }
        let response = try await client.send(
            APIRequest(
                method: .get,
                path: "/search",
                query: queryItems,
                expectedAccountID: accountID
            )
        )
        try response.requireSuccess()
        try Task.checkCancellation()
        let decoded = try decoder.decode(response.body, limit: boundedLimit)
        return filters.isMessageOnly ? GlobalSearchResults(messages: decoded.messages) : decoded
    }
}

/// Native equivalent of the separate legacy `ChatService.searchUsers` call.
/// It intentionally does not use the Communities adapter because that request
/// has no account ownership gate and could race an account switch.
public actor LiveGlobalUserSearchRemoteSource: GlobalUserSearchRemoteSource {
    public static let maximumLimit = 50

    private let client: any NexusHTTPClient
    private let decoder: GlobalSearchWireDecoder

    public init(
        client: any NexusHTTPClient,
        mediaBaseURL: URL? = nil
    ) {
        self.client = client
        decoder = GlobalSearchWireDecoder(mediaBaseURL: mediaBaseURL)
    }

    public func searchUsers(
        query: String,
        accountID: AccountID,
        currentUserID: String,
        limit: Int = 12
    ) async throws -> [GlobalSearchUserResult] {
        let clean = try GlobalSearchInput.validated(
            query,
            maximumCharacters: 128
        )
        let boundedLimit = max(1, min(limit, Self.maximumLimit))
        let response = try await client.send(
            APIRequest(
                method: .get,
                path: "/users/search",
                query: [
                    URLQueryItem(name: "q", value: clean),
                    URLQueryItem(name: "limit", value: String(boundedLimit)),
                ],
                expectedAccountID: accountID
            )
        )
        try response.requireSuccess()
        try Task.checkCancellation()
        let ownID = currentUserID.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        var seen = Set<String>()
        return try decoder.decodeUsers(
            response.body,
            limit: boundedLimit
        )
        .filter { $0.userID != ownID && seen.insert($0.userID).inserted }
        .sorted { Self.precedes($0, $1, query: clean) }
    }

    private static func precedes(
        _ lhs: GlobalSearchUserResult,
        _ rhs: GlobalSearchUserResult,
        query: String
    ) -> Bool {
        let lhsRank = rank(lhs, query: query)
        let rhsRank = rank(rhs, query: query)
        if lhsRank != rhsRank { return lhsRank < rhsRank }
        let lhsName = lhs.username.isEmpty ? lhs.displayName : lhs.username
        let rhsName = rhs.username.isEmpty ? rhs.displayName : rhs.username
        if lhsName.count != rhsName.count { return lhsName.count < rhsName.count }
        return lhsName.localizedCaseInsensitiveCompare(rhsName) == .orderedAscending
    }

    private static func rank(
        _ user: GlobalSearchUserResult,
        query: String
    ) -> Int {
        let username = user.username.lowercased()
        let name = user.displayName.lowercased()
        if username == query { return 0 }
        if name == query { return 1 }
        if username.hasPrefix(query) { return 2 }
        if name.hasPrefix(query) { return 3 }
        if username.contains(query) { return 6 }
        if name.contains(query) { return 7 }
        return 20
    }
}

public enum GlobalSearchInput {
    public static func validated(
        _ value: String,
        maximumCharacters: Int = 200
    ) throws -> String {
        var clean = value.unicodeScalars.filter {
            !($0.value == 0x200B || $0.value == 0x200C
                || $0.value == 0x200D || $0.value == 0xFEFF)
        }.map(String.init).joined()
        clean = clean.components(
            separatedBy: .whitespacesAndNewlines
        ).filter { !$0.isEmpty }.joined(separator: " ")
        clean = stripDecoration(clean)
        clean = profileTerm(from: clean) ?? clean
        clean = stripDecoration(clean)
        if clean.lowercased().hasPrefix("mailto:") {
            clean = String(clean.dropFirst("mailto:".count))
        }
        clean = stripDecoration(clean)
        while clean.hasPrefix("@") {
            clean = String(clean.dropFirst()).trimmingCharacters(
                in: .whitespaces
            )
        }
        clean = stripDecoration(clean).lowercased()
        guard maximumCharacters >= 2,
              clean.count >= 2,
              clean.unicodeScalars.count <= maximumCharacters,
              clean.utf8.count <= 1_024,
              !clean.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              })
        else { throw GlobalSearchContractError.invalidQuery }
        return clean
    }

    public static func isEligible(_ value: String) -> Bool {
        (try? validated(value)) != nil
    }

    private static func stripDecoration(_ value: String) -> String {
        let decoration = CharacterSet(charactersIn:
            " <>\"'«»‹›‘’“”([{.,;:!?)]}"
        ).union(.whitespacesAndNewlines)
        return value.trimmingCharacters(in: decoration)
    }

    private static func profileTerm(from value: String) -> String? {
        var candidate = value
        if !candidate.contains("://"), !candidate.contains(" "),
           candidate.contains("/")
        {
            let host = candidate.split(separator: "/", maxSplits: 1)
                .first.map(String.init)?.lowercased() ?? ""
            if knownHost(host) { candidate = "https://\(candidate)" }
        }
        guard let components = URLComponents(string: candidate),
              components.scheme != nil
        else { return nil }
        for key in ["username", "user", "user_id", "uid", "q", "id"] {
            if let value = components.queryItems?.first(where: {
                $0.name == key
            })?.value, !value.isEmpty {
                return value.removingPercentEncoding ?? value
            }
        }
        let parts = components.path.split(separator: "/").map {
            String($0).removingPercentEncoding ?? String($0)
        }.filter { !$0.isEmpty }
        if components.scheme == "nexus",
           components.host == "user" || components.host == "profile"
        {
            return parts.last
        }
        if let marker = parts.firstIndex(where: {
            ["u", "user", "users", "profile", "profiles"]
                .contains($0.lowercased())
        }), marker + 1 < parts.count {
            return parts[marker + 1]
        }
        if let last = parts.last, last.hasPrefix("@") { return last }
        if let host = components.host, knownHost(host), parts.count == 1,
           let only = parts.first,
           !["web", "api", "app", "static", "media"]
            .contains(only.lowercased())
        {
            return only
        }
        return nil
    }

    private static func knownHost(_ value: String) -> Bool {
        let host = value.lowercased().split(separator: ":").first
            .map(String.init) ?? ""
        return host == "nexus-corp.ru" || host.hasSuffix(".nexus-corp.ru")
            || host == "nexus.chat" || host.hasSuffix(".nexus.chat")
    }
}

public struct GlobalSearchWireDecoder: Sendable {
    private static let maximumWireItemsPerSection = 500
    private let mediaBaseURL: URL?

    public init(mediaBaseURL: URL? = nil) {
        self.mediaBaseURL = mediaBaseURL
    }

    public func decode(_ data: Data, limit: Int) throws -> GlobalSearchResults {
        let root: Any
        do {
            root = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw GlobalSearchContractError.malformedResponse
        }
        guard let object = root as? [String: Any],
              ["messages", "groups", "channels", "users"].contains(where: {
                  object[$0] != nil
              })
        else { throw GlobalSearchContractError.malformedResponse }

        let boundedLimit = max(1, min(limit, LiveGlobalSearchRemoteSource.maximumLimit))
        return GlobalSearchResults(
            messages: try messages(object["messages"], limit: boundedLimit),
            groups: try chats(
                object["groups"],
                kind: .group,
                limit: boundedLimit
            ),
            channels: try chats(
                object["channels"],
                kind: .channel,
                limit: boundedLimit
            ),
            users: try users(object["users"], limit: boundedLimit)
        )
    }

    public func decodeUsers(
        _ data: Data,
        limit: Int
    ) throws -> [GlobalSearchUserResult] {
        let root: Any
        do {
            root = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw GlobalSearchContractError.malformedResponse
        }
        let list: Any?
        if root is [Any] {
            list = root
        } else if let object = root as? [String: Any] {
            list = ["users", "results", "items", "data"].lazy
                .compactMap { object[$0] }
                .first(where: { $0 is [Any] })
        } else {
            list = nil
        }
        guard let list else {
            throw GlobalSearchContractError.malformedResponse
        }
        let boundedLimit = max(
            1,
            min(limit, LiveGlobalUserSearchRemoteSource.maximumLimit)
        )
        return try users(list, limit: boundedLimit)
    }

    private func messages(
        _ value: Any?,
        limit: Int
    ) throws -> [GlobalSearchMessageResult] {
        try decodeArray(value, limit: limit) { item in
            guard let messageID = identifier(
                first(item, ["message_id", "messageId", "id"])
            ), let chatID = identifier(first(item, ["chat_id", "chatId"]))
            else { return nil }
            return GlobalSearchMessageResult(
                messageID: messageID,
                chatID: chatID,
                title: display(
                    first(item, ["chat_title", "chatTitle", "title"]),
                    fallback: "Сообщение"
                ),
                preview: display(
                    first(item, ["preview", "text", "content", "body"]),
                    fallback: ""
                )
            )
        }
    }

    private func chats(
        _ value: Any?,
        kind: ChatKind,
        limit: Int
    ) throws -> [GlobalSearchChatResult] {
        try decodeArray(value, limit: limit) { item in
            guard let chatID = identifier(
                first(item, ["chat_id", "chatId", "id"])
            ) else { return nil }
            return GlobalSearchChatResult(
                chatID: chatID,
                kind: kind,
                title: display(
                    first(item, ["chat_title", "chatTitle", "title", "name"]),
                    fallback: kind == .group ? "Группа" : "Канал"
                ),
                preview: display(
                    first(item, ["preview", "description", "text"]),
                    fallback: ""
                )
            )
        }
    }

    private func users(
        _ value: Any?,
        limit: Int
    ) throws -> [GlobalSearchUserResult] {
        try decodeArray(value, limit: limit) { item in
            guard let userID = identifier(
                first(item, ["user_id", "userId", "id"])
            ) else { return nil }
            let username = display(first(item, ["username"]), fallback: "")
            return GlobalSearchUserResult(
                userID: userID,
                displayName: display(
                    first(item, ["display_name", "displayName", "name"]),
                    fallback: username.isEmpty ? "Пользователь" : username
                ),
                username: username,
                avatarURL: url(
                    display(
                        first(
                            item,
                            ["avatar_url", "avatarUrl", "photo_url", "photoUrl"]
                        ),
                        fallback: ""
                    )
                )
            )
        }
    }

    private func decodeArray<Value>(
        _ value: Any?,
        limit: Int,
        transform: ([String: Any]) -> Value?
    ) throws -> [Value] {
        guard let value else { return [] }
        guard let raw = value as? [Any],
              raw.count <= Self.maximumWireItemsPerSection
        else { throw GlobalSearchContractError.malformedResponse }

        var decoded: [Value] = []
        decoded.reserveCapacity(min(raw.count, limit))
        for rawItem in raw.prefix(limit) {
            guard let item = rawItem as? [String: Any],
                  let result = transform(item)
            else { throw GlobalSearchContractError.malformedResponse }
            decoded.append(result)
        }
        return decoded
    }

    private func first(_ object: [String: Any], _ keys: [String]) -> Any? {
        for key in keys {
            if let value = object[key], !(value is NSNull) { return value }
        }
        return nil
    }

    private func identifier(_ value: Any?) -> String? {
        guard let value = value as? String else { return nil }
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty,
              clean.utf8.count <= 512,
              !clean.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              })
        else { return nil }
        return clean
    }

    private func display(_ value: Any?, fallback: String) -> String {
        guard let value = value as? String else { return fallback }
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return fallback }
        return String(clean.prefix(2_048))
    }

    private func url(_ value: String) -> URL? {
        guard !value.isEmpty else { return nil }
        let candidate: URL?
        if let absolute = URL(string: value), absolute.scheme != nil {
            candidate = absolute
        } else if let mediaBaseURL {
            candidate = URL(string: value, relativeTo: mediaBaseURL)?.absoluteURL
        } else {
            candidate = nil
        }
        guard let candidate,
              var components = URLComponents(
                  url: candidate,
                  resolvingAgainstBaseURL: false
              ),
              let scheme = components.scheme?.lowercased(),
              components.host != nil,
              components.user == nil,
              components.password == nil,
              scheme == "https" || scheme == "http"
        else { return nil }
        if scheme == "http" {
            components.scheme = "https"
            if components.port == 80 { components.port = nil }
        }
        return components.url
    }
}
