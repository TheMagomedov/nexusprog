import Foundation
import NexusCore
import NexusDomain
import Testing
@testable import NexusChatList

@Suite("Chat-list navigation restoration")
struct ChatListRestorationTests {
    @Test("Exact cached route lookup is local-only")
    @MainActor
    func exactCachedLookupNeverRefreshes() async throws {
        let accountID = AccountID("account-a")
        let chatID = ChatID("chat-a")
        let candidate = ChatSummary(
            accountID: accountID,
            chatID: chatID,
            kind: .personal,
            title: "Cached route"
        )
        let repository = RestorationChatListRepository(
            cachedCandidate: candidate
        )
        let store = ChatListStore(
            accountID: accountID,
            repository: repository
        )

        #expect(await store.cachedChatForRestoration(chatID: chatID) == candidate)
        #expect(await repository.cachedRequests == [
            RestorationLookup(accountID: accountID, chatID: chatID),
        ])
        #expect(await repository.refreshCount == 0)
    }

    @Test("A same-ID row from another account fails closed")
    @MainActor
    func sameChatIDCannotCrossAccountBoundary() async {
        let activeAccount = AccountID("active")
        let chatID = ChatID("same-chat")
        let repository = RestorationChatListRepository(
            cachedCandidate: ChatSummary(
                accountID: AccountID("other"),
                chatID: chatID,
                kind: .personal,
                title: "Wrong account"
            )
        )
        let store = ChatListStore(
            accountID: activeAccount,
            repository: repository
        )

        #expect(await store.cachedChatForRestoration(chatID: chatID) == nil)
        #expect(await repository.refreshCount == 0)
    }

    @Test("Malformed IDs are rejected before cache access")
    @MainActor
    func malformedIDDoesNotReachRepository() async {
        let accountID = AccountID("account")
        let repository = RestorationChatListRepository(
            cachedCandidate: nil
        )
        let store = ChatListStore(
            accountID: accountID,
            repository: repository
        )

        #expect(await store.cachedChatForRestoration(
            chatID: ChatID("chat\ncontrol")
        ) == nil)
        #expect(await store.cachedChatForRestoration(
            chatID: ChatID(String(repeating: "x", count: 513))
        ) == nil)
        #expect(await repository.cachedRequests.isEmpty)
        #expect(await repository.refreshCount == 0)
    }
}

private struct RestorationLookup: Equatable, Sendable {
    let accountID: AccountID
    let chatID: ChatID
}

private actor RestorationChatListRepository: ChatListRepository {
    private let cachedCandidate: ChatSummary?
    private(set) var cachedRequests: [RestorationLookup] = []
    private(set) var refreshCount = 0

    init(cachedCandidate: ChatSummary?) {
        self.cachedCandidate = cachedCandidate
    }

    func cachedChats(
        accountID _: AccountID,
        scope _: ChatListScope,
        limit _: Int
    ) async throws -> [ChatSummary] {
        cachedCandidate.map { [$0] } ?? []
    }

    func cachedChat(
        accountID: AccountID,
        chatID: ChatID
    ) async throws -> ChatSummary? {
        cachedRequests.append(RestorationLookup(
            accountID: accountID,
            chatID: chatID
        ))
        return cachedCandidate
    }

    func refreshChats(
        accountID _: AccountID,
        scope _: ChatListScope,
        limit _: Int
    ) async throws -> [ChatSummary] {
        refreshCount += 1
        return []
    }

    func apply(
        _ mutation: ChatListMutation,
        to chat: ChatSummary
    ) async throws -> ChatSummary {
        _ = mutation
        return chat
    }
}
