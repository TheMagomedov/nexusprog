import Foundation
import NexusCore
import NexusDomain
import NexusNetworking
import NexusPersistence
import Observation

public enum ChatManagementAction: String, CaseIterable, Hashable, Identifiable,
    Sendable
{
    case hide
    case show
    case clearForMe
    case clearForEveryone
    case deleteForMe
    case deleteForEveryone

    public var id: Self { self }

    public var isDestructive: Bool {
        switch self {
        case .hide, .show: false
        case .clearForMe, .clearForEveryone, .deleteForMe,
             .deleteForEveryone: true
        }
    }

    public var systemImage: String {
        switch self {
        case .hide: "eye.slash"
        case .show: "eye"
        case .clearForMe: "rectangle.stack.badge.minus"
        case .clearForEveryone: "person.2.slash"
        case .deleteForMe: "rectangle.portrait.and.arrow.right"
        case .deleteForEveryone: "trash"
        }
    }

    public func title(for chat: ChatSummary) -> String {
        switch self {
        case .hide: "Скрыть чат"
        case .show: "Вернуть в список"
        case .clearForMe: "Очистить у меня"
        case .clearForEveryone: "Очистить у всех"
        case .deleteForMe:
            switch chat.kind {
            case .group: "Покинуть группу"
            case .channel: "Отписаться от канала"
            default: "Удалить у меня"
            }
        case .deleteForEveryone:
            switch chat.kind {
            case .group: "Удалить группу"
            case .channel: "Удалить канал"
            default: "Удалить у всех"
            }
        }
    }
}

public enum ChatManagementAvailability: Equatable, Sendable {
    case enabled
    case disabled(reason: String)
}

/// Mirrors the guards in the legacy chat actions sheet. The backend remains
/// the final authorization authority; this policy prevents the native client
/// from advertising owner/admin operations to a role that cannot perform them.
public enum ChatManagementPolicy {
    public static func availability(
        of action: ChatManagementAction,
        for chat: ChatSummary
    ) -> ChatManagementAvailability {
        guard !chat.chatID.isEmpty else {
            return .disabled(reason: "Некорректный идентификатор чата")
        }
        guard chat.kind != .unknown else {
            return .disabled(reason: "Тип чата не подтверждён сервером")
        }
        guard chat.kind != .saved else {
            return .disabled(reason: "Избранное нельзя удалить или скрыть")
        }

        switch action {
        case .hide, .show:
            guard chat.kind == .personal || chat.kind == .secret else {
                return .disabled(
                    reason: "Скрытие доступно только для личных чатов"
                )
            }
        case .clearForMe, .clearForEveryone:
            if chat.kind == .group || chat.kind == .channel {
                guard chat.role == .owner || chat.role == .admin else {
                    return .disabled(
                        reason: "Очистка истории доступна владельцу или администратору"
                    )
                }
            }
        case .deleteForMe:
            break
        case .deleteForEveryone:
            if chat.kind == .group || chat.kind == .channel {
                guard chat.role == .owner else {
                    return .disabled(
                        reason: "Удалить сообщество может только владелец"
                    )
                }
            }
        }
        return .enabled
    }
}

public enum HiddenChatNavigationPolicy {
    public static func allowsOpen(
        _ chat: ChatSummary,
        expectedAccountID: AccountID,
        deviceOwnerAuthenticated: Bool
    ) -> Bool {
        let id = chat.chatID.rawValue
        return deviceOwnerAuthenticated
            && chat.accountID == expectedAccountID
            && (chat.kind == .personal || chat.kind == .secret)
            && !id.isEmpty
            && id == id.trimmingCharacters(in: .whitespacesAndNewlines)
            && id.utf8.count <= 512
            && !id.unicodeScalars.contains(where: {
                CharacterSet.controlCharacters.contains($0)
            })
    }
}

public enum ChatManagementOutcome: Equatable, Sendable {
    case visibilityChanged(isHidden: Bool)
    case historyCleared(forEveryone: Bool)
    case removed(forEveryone: Bool)
}

public enum ChatManagementContractError: LocalizedError, Equatable, Sendable {
    case accountMismatch
    case invalidIdentifier
    case forbidden(String)

    public var errorDescription: String? {
        switch self {
        case .accountMismatch:
            "Активный аккаунт изменился. Действие отменено."
        case .invalidIdentifier:
            "Некорректный идентификатор чата."
        case let .forbidden(reason): reason
        }
    }
}

public protocol ChatManagementRemoteSource: Sendable {
    func perform(
        _ action: ChatManagementAction,
        on chat: ChatSummary,
        expectedAccountID: AccountID
    ) async throws -> ChatManagementOutcome

    func fetchHiddenChats(
        accountID: AccountID,
        limit: Int
    ) async throws -> [ChatSummary]
}

/// Exact adapter for the confirmed legacy routes:
/// PATCH `/chats/{id}` with `is_hidden`, DELETE history `me`/`all`, and
/// DELETE `/chats/{id}?for_everyone=...`.
public actor LiveChatManagementRemoteSource: ChatManagementRemoteSource {
    private let client: any NexusHTTPClient
    private let decoder: ChatListWireDecoder

    public init(
        client: any NexusHTTPClient,
        mediaBaseURL: URL? = nil
    ) {
        self.client = client
        decoder = ChatListWireDecoder(mediaBaseURL: mediaBaseURL)
    }

    public func perform(
        _ action: ChatManagementAction,
        on chat: ChatSummary,
        expectedAccountID: AccountID
    ) async throws -> ChatManagementOutcome {
        try Self.validateAccount(expectedAccountID)
        guard chat.accountID == expectedAccountID else {
            throw ChatManagementContractError.accountMismatch
        }
        let availability = ChatManagementPolicy.availability(
            of: action,
            for: chat
        )
        guard case .enabled = availability else {
            if case let .disabled(reason) = availability {
                throw ChatManagementContractError.forbidden(reason)
            }
            throw ChatManagementContractError.forbidden(
                "Действие недоступно"
            )
        }

        let id = try Self.pathSegment(chat.chatID.rawValue)
        let request: APIRequest
        let outcome: ChatManagementOutcome
        switch action {
        case .hide, .show:
            let hidden = action == .hide
            request = try .json(
                method: .patch,
                path: "/chats/\(id)",
                body: ChatVisibilityBody(isHidden: hidden),
                expectedAccountID: expectedAccountID,
                timeout: .seconds(30)
            )
            outcome = .visibilityChanged(isHidden: hidden)
        case .clearForMe, .clearForEveryone:
            let forEveryone = action == .clearForEveryone
            request = APIRequest(
                method: .delete,
                path: "/chats/\(id)/history/\(forEveryone ? "all" : "me")",
                expectedAccountID: expectedAccountID,
                timeout: .seconds(30)
            )
            outcome = .historyCleared(forEveryone: forEveryone)
        case .deleteForMe, .deleteForEveryone:
            let forEveryone = action == .deleteForEveryone
            request = APIRequest(
                method: .delete,
                path: "/chats/\(id)",
                query: [URLQueryItem(
                    name: "for_everyone",
                    value: forEveryone ? "true" : "false"
                )],
                expectedAccountID: expectedAccountID,
                timeout: .seconds(30)
            )
            outcome = .removed(forEveryone: forEveryone)
        }

        let response = try await client.send(request)
        // The verified legacy client treats an already absent chat (404) or a
        // lost membership (403) as removed locally, but only for DELETE chat.
        if case .removed = outcome,
           response.statusCode == 403 || response.statusCode == 404
        {
            return outcome
        }
        try response.requireSuccess()
        try Task.checkCancellation()
        return outcome
    }

    public func fetchHiddenChats(
        accountID: AccountID,
        limit: Int
    ) async throws -> [ChatSummary] {
        try Self.validateAccount(accountID)
        let response = try await client.send(APIRequest(
            method: .get,
            path: "/chats/",
            query: [URLQueryItem(name: "include_hidden", value: "true")],
            expectedAccountID: accountID,
            timeout: .seconds(30)
        ))
        try response.requireSuccess()
        try Task.checkCancellation()
        return Array(try decoder.decodeHidden(
            response.body,
            accountID: accountID,
            limit: limit
        ))
    }

    private static func validateAccount(_ value: AccountID) throws {
        let raw = value.rawValue
        guard !raw.isEmpty, raw.utf8.count <= 256,
              raw == raw.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              })
        else { throw ChatManagementContractError.invalidIdentifier }
    }

    private static func pathSegment(_ value: String) throws -> String {
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean == value, clean.utf8.count <= 512,
              !clean.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              })
        else { throw ChatManagementContractError.invalidIdentifier }
        let allowed = CharacterSet.alphanumerics.union(
            CharacterSet(charactersIn: "-._~")
        )
        guard let encoded = clean.addingPercentEncoding(
            withAllowedCharacters: allowed
        ), !encoded.isEmpty else {
            throw ChatManagementContractError.invalidIdentifier
        }
        return encoded
    }
}

private struct ChatVisibilityBody: Encodable, Sendable {
    let isHidden: Bool

    enum CodingKeys: String, CodingKey {
        case isHidden = "is_hidden"
    }
}

public struct ChatManagementCompletion: Equatable, Sendable {
    public let sequence: UInt64
    public let chatID: ChatID
    public let action: ChatManagementAction
    public let outcome: ChatManagementOutcome

    public init(
        sequence: UInt64,
        chatID: ChatID,
        action: ChatManagementAction,
        outcome: ChatManagementOutcome
    ) {
        self.sequence = sequence
        self.chatID = chatID
        self.action = action
        self.outcome = outcome
    }
}

/// Account-scoped presentation state for destructive chat operations and the
/// server-backed hidden-chat list. Row suppression is optimistic; failures
/// restore the row, while success remains suppressed until authoritative list
/// refresh no longer returns it.
@MainActor
@Observable
public final class ChatManagementStore {
    public let accountID: AccountID
    public private(set) var hiddenChats: [ChatSummary] = []
    public private(set) var hiddenPhase: ChatListPhase = .idle
    public private(set) var hiddenErrorMessage: String?
    public private(set) var operationErrorMessage: String?
    public private(set) var operationMessage: String?
    public private(set) var lastCompletion: ChatManagementCompletion?

    @ObservationIgnored private let remote: any ChatManagementRemoteSource
    @ObservationIgnored private let cache: (any ChatCache)?
    @ObservationIgnored private let hiddenLimit: Int
    @ObservationIgnored private var hiddenLoadTask: Task<Void, Never>?
    @ObservationIgnored private var operationTasks:
        [ChatID: Task<Void, Never>] = [:]
    @ObservationIgnored private var suppressedChatIDs: Set<ChatID> = []
    @ObservationIgnored private var hiddenRollbacks:
        [ChatID: (index: Int, chat: ChatSummary)] = [:]
    @ObservationIgnored private var completionSequence: UInt64 = 0

    public init(
        accountID: AccountID,
        remote: any ChatManagementRemoteSource,
        cache: (any ChatCache)? = nil,
        hiddenLimit: Int = 500
    ) {
        self.accountID = accountID
        self.remote = remote
        self.cache = cache
        self.hiddenLimit = max(1, min(hiddenLimit, 1_000))
    }

    deinit {
        hiddenLoadTask?.cancel()
        for task in operationTasks.values { task.cancel() }
    }

    public func availability(
        of action: ChatManagementAction,
        for chat: ChatSummary
    ) -> ChatManagementAvailability {
        guard chat.accountID == accountID else {
            return .disabled(reason: "Чат принадлежит другому аккаунту")
        }
        if operationTasks[chat.chatID] != nil {
            return .disabled(reason: "Действие уже выполняется")
        }
        return ChatManagementPolicy.availability(of: action, for: chat)
    }

    public func isBusy(_ chatID: ChatID) -> Bool {
        operationTasks[chatID] != nil
    }

    public func isSuppressed(_ chatID: ChatID) -> Bool {
        suppressedChatIDs.contains(chatID)
    }

    public func startHiddenChats() {
        guard hiddenPhase == .idle, hiddenLoadTask == nil else { return }
        refreshHiddenChats()
    }

    public func refreshHiddenChats() {
        guard hiddenLoadTask == nil else { return }
        hiddenPhase = hiddenChats.isEmpty ? .loading : .content
        hiddenErrorMessage = nil
        let remote = remote
        let accountID = accountID
        let limit = hiddenLimit
        hiddenLoadTask = Task { [weak self] in
            do {
                let received = try await remote.fetchHiddenChats(
                    accountID: accountID,
                    limit: limit
                )
                guard !Task.isCancelled, let self else { return }
                let unique = Dictionary(
                    received
                        .filter {
                            $0.accountID == accountID && !$0.chatID.isEmpty
                        }
                        .map { ($0.chatID, $0) },
                    uniquingKeysWith: { current, candidate in
                        candidate.version >= current.version
                            ? candidate : current
                    }
                )
                self.hiddenChats = Array(
                    ChatListOrdering.sorted(unique.values).prefix(limit)
                )
                self.hiddenPhase = self.hiddenChats.isEmpty ? .empty : .content
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.hiddenErrorMessage = Self.copy(error)
                self.hiddenPhase = self.hiddenChats.isEmpty
                    ? .failed : .content
            }
            self?.hiddenLoadTask = nil
        }
    }

    public func apply(
        _ action: ChatManagementAction,
        to chat: ChatSummary
    ) {
        guard operationTasks[chat.chatID] == nil,
              case .enabled = availability(of: action, for: chat)
        else { return }

        operationErrorMessage = nil
        operationMessage = nil
        let hiddenIndex = hiddenChats.firstIndex {
            $0.chatID == chat.chatID
        }
        let shouldSuppress = action == .hide
            || action == .deleteForMe
            || action == .deleteForEveryone
        if shouldSuppress { suppressedChatIDs.insert(chat.chatID) }
        if action == .show || shouldSuppress {
            if let hiddenIndex {
                hiddenRollbacks[chat.chatID] = (hiddenIndex, chat)
            }
            hiddenChats.removeAll { $0.chatID == chat.chatID }
            if hiddenChats.isEmpty, hiddenPhase == .content {
                hiddenPhase = .empty
            }
        }

        let remote = remote
        let cache = cache
        let accountID = accountID
        operationTasks[chat.chatID] = Task { [weak self] in
            do {
                let outcome = try await remote.perform(
                    action,
                    on: chat,
                    expectedAccountID: accountID
                )
                guard !Task.isCancelled, let self else { return }
                var cacheWarning: String?
                if Self.requiresCacheEviction(outcome), let cache {
                    do {
                        try await cache.removeChat(
                            accountID: accountID,
                            chatID: chat.chatID
                        )
                    } catch {
                        // Privacy fallback: if exact-row eviction failed, an
                        // account-only snapshot purge is safer than allowing a
                        // hidden/deleted title to reappear after relaunch.
                        do {
                            try await cache.replaceChats(
                                [],
                                accountID: accountID
                            )
                        } catch {
                            cacheWarning =
                                "Чат изменён на сервере, но локальное хранилище требует повторной синхронизации."
                        }
                    }
                }
                guard !Task.isCancelled else { return }
                self.completionSequence &+= 1
                self.lastCompletion = ChatManagementCompletion(
                    sequence: self.completionSequence,
                    chatID: chat.chatID,
                    action: action,
                    outcome: outcome
                )
                self.operationMessage = Self.successCopy(
                    action: action,
                    chat: chat
                )
                self.operationErrorMessage = cacheWarning
                self.hiddenRollbacks[chat.chatID] = nil
            } catch {
                guard !Task.isCancelled, let self else { return }
                if shouldSuppress {
                    self.suppressedChatIDs.remove(chat.chatID)
                }
                if let rollback = self.hiddenRollbacks.removeValue(
                    forKey: chat.chatID
                ),
                   !self.hiddenChats.contains(where: {
                       $0.chatID == chat.chatID
                   })
                {
                    self.hiddenChats.insert(
                        rollback.chat,
                        at: min(rollback.index, self.hiddenChats.count)
                    )
                    self.hiddenPhase = .content
                }
                self.operationErrorMessage = Self.copy(error)
            }
            self?.operationTasks[chat.chatID] = nil
        }
    }

    public func waitForHiddenLoad() async {
        await hiddenLoadTask?.value
    }

    public func waitForOperation(_ chatID: ChatID) async {
        await operationTasks[chatID]?.value
    }

    public func clearNotices() {
        operationErrorMessage = nil
        operationMessage = nil
    }

    public func cancel() {
        hiddenLoadTask?.cancel()
        hiddenLoadTask = nil
        let unfinished = Set(operationTasks.keys)
        for task in operationTasks.values { task.cancel() }
        operationTasks.removeAll()
        // A cancelled request has no authoritative outcome. Never leave its
        // optimistic row suppression behind as if the server had succeeded.
        suppressedChatIDs.subtract(unfinished)
        for chatID in unfinished {
            guard let rollback = hiddenRollbacks.removeValue(forKey: chatID),
                  !hiddenChats.contains(where: { $0.chatID == chatID })
            else { continue }
            hiddenChats.insert(
                rollback.chat,
                at: min(rollback.index, hiddenChats.count)
            )
        }
        hiddenPhase = hiddenChats.isEmpty ? .idle : .content
    }

    /// Cancels every owned request synchronously and returns a join handle for
    /// account teardown. Keeping the task handles outside the store prevents
    /// non-cooperative transports from outliving a logout purge unnoticed.
    public func beginCancellationBarrier() -> Task<Void, Never> {
        let tasks = [hiddenLoadTask].compactMap { $0 }
            + Array(operationTasks.values)
        cancel()
        return Task {
            for task in tasks { await task.value }
        }
    }

    private static func successCopy(
        action: ChatManagementAction,
        chat: ChatSummary
    ) -> String {
        switch action {
        case .hide: "Чат скрыт"
        case .show: "Чат возвращён в список"
        case .clearForMe: "История очищена у вас"
        case .clearForEveryone: "История очищена у всех"
        case .deleteForMe:
            switch chat.kind {
            case .group: "Вы покинули группу"
            case .channel: "Вы отписались от канала"
            default: "Чат удалён у вас"
            }
        case .deleteForEveryone: "Чат удалён у всех"
        }
    }

    private static func requiresCacheEviction(
        _ outcome: ChatManagementOutcome
    ) -> Bool {
        switch outcome {
        case .visibilityChanged(isHidden: true), .removed:
            true
        case .visibilityChanged(isHidden: false), .historyCleared:
            false
        }
    }

    private static func copy(_ error: Error) -> String {
        NexusUserFacingError.message(for: error)
            ?? "Не удалось выполнить действие. Попробуйте ещё раз."
    }
}
