import Foundation
@testable import NexusChatList
import NexusCore
import NexusDomain
import NexusNetworking
import NexusPersistence
import Testing

@Suite("Chat cache privacy")
struct ChatCachePrivacyTests {
    @Test("Authoritative refresh prunes a server-absent chat")
    func authoritativeRefreshPrunesStaleChat() async throws {
        let path = FileManager.default.temporaryDirectory
            .appending(path: "chat-refresh-\(UUID().uuidString).sqlite").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let database = try NexusDatabase(path: path)
        let accountID = AccountID("account")
        let retained = cachedChat(accountID: accountID, id: "retained")
        let stale = cachedChat(accountID: accountID, id: "stale")
        try await database.upsert([retained, stale])
        let repository = OfflineFirstChatListRepository(
            cache: database,
            remote: SnapshotChatRemote(chats: [retained])
        )

        let refreshed = try await repository.refreshChats(
            accountID: accountID,
            scope: .inbox,
            limit: 100
        )

        #expect(refreshed == [retained])
        #expect(
            try await database.chat(
                accountID: accountID,
                chatID: stale.chatID
            ) == nil
        )
    }

    @Test("Malformed complete-list row preserves the cached snapshot")
    func malformedRemoteRowDoesNotReplaceCache() async throws {
        let path = FileManager.default.temporaryDirectory
            .appending(path: "chat-malformed-\(UUID().uuidString).sqlite").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let database = try NexusDatabase(path: path)
        let accountID = AccountID("account")
        let first = cachedChat(accountID: accountID, id: "cached-first")
        let second = cachedChat(accountID: accountID, id: "cached-second")
        try await database.upsert([first, second])

        let malformedItems = [
            "42",
            #"{"title":"missing id"}"#,
        ]
        for malformedItem in malformedItems {
            let body = Data(
                """
                {"chats":[
                  {"id":"remote-valid","type":"personal","title":"Remote"},
                  \(malformedItem)
                ]}
                """.utf8
            )
            let remote = HTTPChatListRemoteSource(
                client: FixedChatResponseClient(response: HTTPResponse(
                    statusCode: 200,
                    headers: [:],
                    body: body
                ))
            )
            let repository = OfflineFirstChatListRepository(
                cache: database,
                remote: remote
            )

            do {
                _ = try await repository.refreshChats(
                    accountID: accountID,
                    scope: .inbox,
                    limit: 100
                )
                Issue.record("Malformed authoritative response must fail")
            } catch {
                #expect(error as? NexusError == .decoding)
            }

            #expect(
                try await database.chat(
                    accountID: accountID,
                    chatID: first.chatID
                ) == first
            )
            #expect(
                try await database.chat(
                    accountID: accountID,
                    chatID: second.chatID
                ) == second
            )
            #expect(
                try await database.chat(
                    accountID: accountID,
                    chatID: ChatID("remote-valid")
                ) == nil
            )
        }
    }

    @Test("Successful hide cannot reappear from SQLite after offline relaunch")
    @MainActor
    func hideEvictsBeforeOfflineRelaunch() async throws {
        let path = FileManager.default.temporaryDirectory
            .appending(path: "chat-hide-\(UUID().uuidString).sqlite").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let database = try NexusDatabase(path: path)
        let accountID = AccountID("account")
        let hidden = cachedChat(accountID: accountID, id: "hidden")
        try await database.upsert([hidden])
        let management = ChatManagementStore(
            accountID: accountID,
            remote: SuccessfulManagementRemote(),
            cache: database
        )

        management.apply(.hide, to: hidden)
        await management.waitForOperation(hidden.chatID)

        #expect(management.lastCompletion?.outcome == .visibilityChanged(
            isHidden: true
        ))
        let relaunched = try NexusDatabase(path: path)
        let offlineRepository = OfflineFirstChatListRepository(
            cache: relaunched,
            remote: OfflineChatRemote()
        )
        let cached = try await offlineRepository.cachedChats(
            accountID: accountID,
            scope: .inbox,
            limit: 100
        )
        #expect(cached.isEmpty)
    }

    @Test("Successful delete evicts only the selected cached chat")
    @MainActor
    func deleteEvictsExactCachedChat() async throws {
        let path = FileManager.default.temporaryDirectory
            .appending(path: "chat-delete-\(UUID().uuidString).sqlite").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let database = try NexusDatabase(path: path)
        let accountID = AccountID("account")
        let deleted = cachedChat(accountID: accountID, id: "deleted")
        let retained = cachedChat(accountID: accountID, id: "retained")
        try await database.upsert([deleted, retained])
        let management = ChatManagementStore(
            accountID: accountID,
            remote: SuccessfulManagementRemote(),
            cache: database
        )

        management.apply(.deleteForMe, to: deleted)
        await management.waitForOperation(deleted.chatID)

        #expect(
            try await database.chat(
                accountID: accountID,
                chatID: deleted.chatID
            ) == nil
        )
        #expect(
            try await database.chat(
                accountID: accountID,
                chatID: retained.chatID
            ) == retained
        )
    }
}

private actor SnapshotChatRemote: ChatListRemoteSource {
    let chats: [ChatSummary]

    init(chats: [ChatSummary]) { self.chats = chats }

    func fetchChats(
        accountID: AccountID,
        limit: Int
    ) -> [ChatSummary] {
        Array(chats.filter { $0.accountID == accountID }.prefix(limit))
    }

    func apply(
        _ mutation: ChatListMutation,
        to chat: ChatSummary
    ) -> ChatSummary {
        _ = mutation
        return chat
    }
}

private struct FixedChatResponseClient: NexusHTTPClient {
    let response: HTTPResponse

    func send(_ request: APIRequest) async throws -> HTTPResponse {
        _ = request
        return response
    }
}

private actor OfflineChatRemote: ChatListRemoteSource {
    func fetchChats(
        accountID: AccountID,
        limit: Int
    ) throws -> [ChatSummary] {
        _ = accountID
        _ = limit
        throw NexusError.transport
    }

    func apply(
        _ mutation: ChatListMutation,
        to chat: ChatSummary
    ) throws -> ChatSummary {
        _ = mutation
        _ = chat
        throw NexusError.transport
    }
}

private actor SuccessfulManagementRemote: ChatManagementRemoteSource {
    func perform(
        _ action: ChatManagementAction,
        on chat: ChatSummary,
        expectedAccountID: AccountID
    ) throws -> ChatManagementOutcome {
        guard chat.accountID == expectedAccountID else {
            throw ChatManagementContractError.accountMismatch
        }
        return switch action {
        case .hide: .visibilityChanged(isHidden: true)
        case .show: .visibilityChanged(isHidden: false)
        case .clearForMe: .historyCleared(forEveryone: false)
        case .clearForEveryone: .historyCleared(forEveryone: true)
        case .deleteForMe: .removed(forEveryone: false)
        case .deleteForEveryone: .removed(forEveryone: true)
        }
    }

    func fetchHiddenChats(
        accountID: AccountID,
        limit: Int
    ) -> [ChatSummary] {
        _ = accountID
        _ = limit
        return []
    }
}

private func cachedChat(accountID: AccountID, id: String) -> ChatSummary {
    ChatSummary(
        accountID: accountID,
        chatID: ChatID(id),
        kind: .personal,
        title: id,
        version: 1
    )
}
