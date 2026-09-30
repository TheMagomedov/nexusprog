import Foundation
@testable import NexusChatList
import NexusCore
import NexusDomain
import NexusNetworking
import XCTest

final class ChatManagementContractTests: XCTestCase {
    func testExistingListReadAndMutationAreAccountScopedAndEncodeChatID()
        async throws
    {
        let client = ChatManagementRecordingClient(responses: [
            HTTPResponse(
                statusCode: 200,
                headers: [:],
                body: Data("{\"chats\":[]}".utf8)
            ),
            HTTPResponse(statusCode: 204, headers: [:], body: Data()),
        ])
        let remote = HTTPChatListRemoteSource(client: client)
        let accountID = AccountID("account")

        _ = try await remote.fetchChats(accountID: accountID, limit: 20)
        _ = try await remote.apply(
            .archive,
            to: managedChat(
                accountID: accountID,
                id: "chat/with space"
            )
        )

        let requests = await client.recordedRequests()
        XCTAssertEqual(requests.map(\.path), [
            "/chats/",
            "/chats/chat%2Fwith%20space",
        ])
        XCTAssertTrue(requests.allSatisfy {
            $0.expectedAccountID == accountID
        })
    }

    func testHideUsesExactPatchBodyAndAccountGate() async throws {
        let client = ChatManagementRecordingClient(statusCodes: [204])
        let remote = LiveChatManagementRemoteSource(client: client)
        let accountID = AccountID("account-1")
        let chat = managedChat(
            accountID: accountID,
            id: "personal/with slash",
            kind: .personal
        )

        let outcome = try await remote.perform(
            .hide,
            on: chat,
            expectedAccountID: accountID
        )

        XCTAssertEqual(outcome, .visibilityChanged(isHidden: true))
        let recorded = await client.recordedRequests()
        let request = try XCTUnwrap(recorded.first)
        XCTAssertEqual(request.method, .patch)
        XCTAssertEqual(request.path, "/chats/personal%2Fwith%20slash")
        XCTAssertEqual(request.expectedAccountID, accountID)
        let body = try XCTUnwrap(request.body)
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: body) as? [String: Any]
        )
        XCTAssertEqual(object["is_hidden"] as? Bool, true)
    }

    func testHistoryRoutesAreExactAndNeverUseQueryAliases() async throws {
        let client = ChatManagementRecordingClient(statusCodes: [200, 204])
        let remote = LiveChatManagementRemoteSource(client: client)
        let accountID = AccountID("account")
        let chat = managedChat(accountID: accountID, id: "chat-1")

        _ = try await remote.perform(
            .clearForMe,
            on: chat,
            expectedAccountID: accountID
        )
        _ = try await remote.perform(
            .clearForEveryone,
            on: chat,
            expectedAccountID: accountID
        )

        let requests = await client.recordedRequests()
        XCTAssertEqual(requests.map(\.method), [.delete, .delete])
        XCTAssertEqual(requests.map(\.path), [
            "/chats/chat-1/history/me",
            "/chats/chat-1/history/all",
        ])
        XCTAssertTrue(requests.allSatisfy(\.query.isEmpty))
        XCTAssertTrue(requests.allSatisfy { $0.expectedAccountID == accountID })
    }

    func testDeleteUsesForEveryoneBooleanQueryAndTreatsLegacy404AsRemoved()
        async throws
    {
        let client = ChatManagementRecordingClient(statusCodes: [404])
        let remote = LiveChatManagementRemoteSource(client: client)
        let accountID = AccountID("account")
        let chat = managedChat(accountID: accountID, id: "chat-1")

        let outcome = try await remote.perform(
            .deleteForEveryone,
            on: chat,
            expectedAccountID: accountID
        )

        XCTAssertEqual(outcome, .removed(forEveryone: true))
        let recorded = await client.recordedRequests()
        let request = try XCTUnwrap(recorded.first)
        XCTAssertEqual(request.method, .delete)
        XCTAssertEqual(request.path, "/chats/chat-1")
        XCTAssertEqual(request.query, [
            URLQueryItem(name: "for_everyone", value: "true")
        ])
    }

    func testAccountMismatchFailsBeforeNetwork() async {
        let client = ChatManagementRecordingClient(statusCodes: [204])
        let remote = LiveChatManagementRemoteSource(client: client)
        let chat = managedChat(
            accountID: AccountID("first"),
            id: "chat-1"
        )

        do {
            _ = try await remote.perform(
                .hide,
                on: chat,
                expectedAccountID: AccountID("second")
            )
            XCTFail("Expected account gate")
        } catch let error as ChatManagementContractError {
            XCTAssertEqual(error, .accountMismatch)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        let recorded = await client.recordedRequests()
        XCTAssertTrue(recorded.isEmpty)
    }

    func testRoleAndSecretPolicyFailsClosed() {
        let accountID = AccountID("account")
        let memberGroup = managedChat(
            accountID: accountID,
            id: "group",
            kind: .group,
            role: .member
        )
        let adminGroup = managedChat(
            accountID: accountID,
            id: "admin-group",
            kind: .group,
            role: .admin
        )
        let secret = managedChat(
            accountID: accountID,
            id: "secret",
            kind: .secret
        )
        let unknown = managedChat(
            accountID: accountID,
            id: "unknown",
            kind: .unknown
        )

        XCTAssertEqual(
            ChatManagementPolicy.availability(
                of: .deleteForEveryone,
                for: memberGroup
            ),
            .disabled(reason: "Удалить сообщество может только владелец")
        )
        XCTAssertEqual(
            ChatManagementPolicy.availability(
                of: .clearForEveryone,
                for: adminGroup
            ),
            .enabled
        )
        XCTAssertEqual(
            ChatManagementPolicy.availability(of: .hide, for: secret),
            .enabled
        )
        guard case .disabled = ChatManagementPolicy.availability(
            of: .deleteForMe,
            for: unknown
        ) else { return XCTFail("Unknown chat type must fail closed") }
    }

    func testHiddenChatNavigationRequiresUnlockedMatchingAccount() {
        let accountID = AccountID("account")
        let chat = managedChat(
            accountID: accountID,
            id: "hidden",
            kind: .secret
        )

        XCTAssertFalse(HiddenChatNavigationPolicy.allowsOpen(
            chat,
            expectedAccountID: accountID,
            deviceOwnerAuthenticated: false
        ))
        XCTAssertFalse(HiddenChatNavigationPolicy.allowsOpen(
            chat,
            expectedAccountID: AccountID("other"),
            deviceOwnerAuthenticated: true
        ))
        XCTAssertTrue(HiddenChatNavigationPolicy.allowsOpen(
            chat,
            expectedAccountID: accountID,
            deviceOwnerAuthenticated: true
        ))
    }

    func testHiddenListRequiresExplicitServerFlag() async throws {
        let body = Data(
            """
            {"chats":[
              {"id":"visible","type":"personal","name":"Visible"},
              {"id":"hidden","type":"secret","name":"Hidden","is_hidden":true},
              {"id":"alias","type":"personal","name":"Alias","isHidden":true}
            ]}
            """.utf8
        )
        let client = ChatManagementRecordingClient(
            responses: [HTTPResponse(statusCode: 200, headers: [:], body: body)]
        )
        let remote = LiveChatManagementRemoteSource(client: client)
        let accountID = AccountID("account")

        let chats = try await remote.fetchHiddenChats(
            accountID: accountID,
            limit: 50
        )

        XCTAssertEqual(chats.map(\.chatID), [ChatID("hidden"), ChatID("alias")])
        let recorded = await client.recordedRequests()
        let request = try XCTUnwrap(recorded.first)
        XCTAssertEqual(request.method, .get)
        XCTAssertEqual(request.path, "/chats/")
        XCTAssertEqual(request.query, [
            URLQueryItem(name: "include_hidden", value: "true")
        ])
        XCTAssertEqual(request.expectedAccountID, accountID)
    }

    @MainActor
    func testStoreRollsBackOptimisticHideWhenServerRejects() async {
        let client = ChatManagementRecordingClient(statusCodes: [500])
        let accountID = AccountID("account")
        let store = ChatManagementStore(
            accountID: accountID,
            remote: LiveChatManagementRemoteSource(client: client)
        )
        let chat = managedChat(accountID: accountID, id: "chat")

        store.apply(.hide, to: chat)
        XCTAssertTrue(store.isSuppressed(chat.chatID))
        await store.waitForOperation(chat.chatID)

        XCTAssertFalse(store.isSuppressed(chat.chatID))
        XCTAssertNil(store.lastCompletion)
        XCTAssertNotNil(store.operationErrorMessage)
    }

    @MainActor
    func testStoreKeepsRemovedRowSuppressedAndPublishesCompletion()
        async
    {
        let client = ChatManagementRecordingClient(statusCodes: [204])
        let accountID = AccountID("account")
        let store = ChatManagementStore(
            accountID: accountID,
            remote: LiveChatManagementRemoteSource(client: client)
        )
        let chat = managedChat(accountID: accountID, id: "chat")

        store.apply(.deleteForMe, to: chat)
        await store.waitForOperation(chat.chatID)

        XCTAssertTrue(store.isSuppressed(chat.chatID))
        XCTAssertEqual(store.lastCompletion?.chatID, chat.chatID)
        XCTAssertEqual(store.lastCompletion?.action, .deleteForMe)
        XCTAssertEqual(
            store.lastCompletion?.outcome,
            .removed(forEveryone: false)
        )
        XCTAssertEqual(store.operationMessage, "Чат удалён у вас")
    }

    @MainActor
    func testStoreNeverPublishesArbitraryLocalizedErrorPayloads() async {
        let accountID = AccountID("account")
        let store = ChatManagementStore(
            accountID: accountID,
            remote: SensitiveChatManagementRemote()
        )
        let chat = managedChat(accountID: accountID, id: "chat")

        store.startHiddenChats()
        await store.waitForHiddenLoad()
        XCTAssertEqual(
            store.hiddenErrorMessage,
            "Не удалось выполнить действие. Попробуйте ещё раз."
        )

        store.apply(.hide, to: chat)
        await store.waitForOperation(chat.chatID)
        XCTAssertEqual(
            store.operationErrorMessage,
            "Не удалось выполнить действие. Попробуйте ещё раз."
        )
        XCTAssertFalse(store.hiddenErrorMessage?.contains("token=") == true)
        XCTAssertFalse(store.operationErrorMessage?.contains("token=") == true)
    }
}

private struct SensitiveChatManagementRemote: ChatManagementRemoteSource {
    func perform(
        _ action: ChatManagementAction,
        on chat: ChatSummary,
        expectedAccountID: AccountID
    ) async throws -> ChatManagementOutcome {
        throw SensitiveChatManagementError()
    }

    func fetchHiddenChats(
        accountID: AccountID,
        limit: Int
    ) async throws -> [ChatSummary] {
        throw SensitiveChatManagementError()
    }
}

private struct SensitiveChatManagementError: LocalizedError, Sendable {
    var errorDescription: String? {
        "https://internal.nexus.test/chats?token=secret server_reason=debug"
    }
}

private actor ChatManagementRecordingClient: NexusHTTPClient {
    private var requests: [APIRequest] = []
    private var responses: [HTTPResponse]

    init(statusCodes: [Int]) {
        responses = statusCodes.map {
            HTTPResponse(statusCode: $0, headers: [:], body: Data())
        }
    }

    init(responses: [HTTPResponse]) {
        self.responses = responses
    }

    func send(_ request: APIRequest) async throws -> HTTPResponse {
        requests.append(request)
        guard !responses.isEmpty else { throw NexusError.transport }
        return responses.removeFirst()
    }

    func recordedRequests() -> [APIRequest] { requests }
}

private func managedChat(
    accountID: AccountID,
    id: String,
    kind: ChatKind = .personal,
    role: ChatRole = .member
) -> ChatSummary {
    ChatSummary(
        accountID: accountID,
        chatID: ChatID(id),
        kind: kind,
        title: "Chat",
        role: role
    )
}
