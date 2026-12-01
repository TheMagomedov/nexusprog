import Foundation
@testable import NexusChatList
import NexusDomain
import NexusNetworking
import XCTest

@MainActor
final class ChatListStoreTests: XCTestCase {
    func testCachedRowsRemainVisibleWhenRefreshFails() async {
        let accountID = AccountID("account")
        let cached = makeChat(
            accountID: accountID,
            id: "cached",
            title: "Сохранённый чат",
            unread: 3
        )
        let repository = StubChatListRepository(
            cached: [.inbox: [cached]],
            refreshed: [:],
            refreshError: .offline
        )
        let store = ChatListStore(
            accountID: accountID,
            repository: repository
        )

        store.start()
        await store.waitForCurrentLoad()

        XCTAssertEqual(store.chats.map(\.chatID), [ChatID("cached")])
        XCTAssertEqual(store.phase, .content)
        XCTAssertEqual(store.dataOrigin, .cache)
        XCTAssertTrue(store.isShowingCachedFallback)
        XCTAssertEqual(store.unreadTotal, 3)
        XCTAssertEqual(
            store.lastErrorMessage,
            "Показаны сохранённые чаты. "
                + "Нет подключения. Проверьте интернет и повторите."
        )
        XCTAssertFalse(
            store.lastErrorMessage?.contains("internal.nexus.test") ?? true,
            "A LocalizedError diagnostic must not cross the UI boundary"
        )
    }

    func testCachedFallbackNoticeRemainsVisibleDuringRetry() async {
        let accountID = AccountID("account")
        let cached = makeChat(
            accountID: accountID,
            id: "cached",
            title: "Сохранённый чат"
        )
        let repository = StubChatListRepository(
            cached: [.inbox: [cached]],
            refreshed: [:],
            refreshError: .offline,
            refreshDelay: .milliseconds(80)
        )
        let store = ChatListStore(
            accountID: accountID,
            repository: repository
        )

        store.start()
        await store.waitForCurrentLoad()
        XCTAssertTrue(store.isShowingCachedFallback)

        store.refresh()
        for _ in 0..<100 {
            if store.isRefreshing { break }
            await Task.yield()
        }

        XCTAssertTrue(store.isRefreshing)
        XCTAssertTrue(store.isShowingCachedFallback)
        await store.waitForCurrentLoad()
        XCTAssertTrue(store.isShowingCachedFallback)
    }

    func testAuthoritativeReconciliationRejectsCacheFallback() async {
        let accountID = AccountID("account")
        let repository = StubChatListRepository(
            cached: [.inbox: [
                makeChat(
                    accountID: accountID,
                    id: "cached",
                    title: "Cached"
                ),
            ]],
            refreshed: [:],
            refreshError: .offline
        )
        var authoritativeCallbacks = 0
        let store = ChatListStore(
            accountID: accountID,
            repository: repository,
            authoritativeRefreshHandler: { authoritativeCallbacks += 1 }
        )

        let reconciled = await store.reconcileAuthoritatively()
        XCTAssertFalse(reconciled)
        XCTAssertEqual(authoritativeCallbacks, 0, "Cached membership must not wake account senders")
        XCTAssertEqual(store.dataOrigin, .cache)
    }

    func testAuthoritativeReconciliationAcceptsExactRemoteGeneration() async {
        let accountID = AccountID("account")
        let remote = makeChat(
            accountID: accountID,
            id: "remote",
            title: "Remote"
        )
        var authoritativeCallbacks = 0
        let store = ChatListStore(
            accountID: accountID,
            repository: StubChatListRepository(
                cached: [:],
                refreshed: [.inbox: [remote]]
            ),
            authoritativeRefreshHandler: { authoritativeCallbacks += 1 }
        )

        let reconciled = await store.reconcileAuthoritatively()
        XCTAssertTrue(reconciled)
        XCTAssertEqual(authoritativeCallbacks, 1)
        XCTAssertEqual(store.chats.map(\.chatID), [ChatID("remote")])
        XCTAssertEqual(store.dataOrigin, .remote)
    }

    func testRemoteRowsReplaceCacheAndUseStableOrdering() async {
        let accountID = AccountID("account")
        let cached = makeChat(
            accountID: accountID,
            id: "old",
            title: "Старый"
        )
        let recent = Date(timeIntervalSince1970: 300)
        let pinned = makeChat(
            accountID: accountID,
            id: "pinned",
            title: "Закреплённый",
            date: Date(timeIntervalSince1970: 100),
            pinned: true
        )
        let newest = makeChat(
            accountID: accountID,
            id: "newest",
            title: "Новый",
            date: recent
        )
        let repository = StubChatListRepository(
            cached: [.inbox: [cached]],
            refreshed: [.inbox: [newest, pinned]]
        )
        let store = ChatListStore(
            accountID: accountID,
            repository: repository
        )

        store.start()
        await store.waitForCurrentLoad()

        XCTAssertEqual(
            store.chats.map(\.chatID),
            [ChatID("pinned"), ChatID("newest")]
        )
        XCTAssertEqual(store.dataOrigin, .remote)
        XCTAssertEqual(store.phase, .content)
        XCTAssertFalse(store.isShowingCachedFallback)
        XCTAssertNotNil(store.lastSuccessfulRefreshAt)
    }

    func testSearchMatchesTitleSubtitleAndStableID() async {
        let accountID = AccountID("account")
        let project = makeChat(
            accountID: accountID,
            id: "project-42",
            title: "Проект Нексус",
            subtitle: "Новая сборка"
        )
        let family = makeChat(
            accountID: accountID,
            id: "family",
            title: "Семья",
            subtitle: "Фотография"
        )
        let repository = StubChatListRepository(
            cached: [:],
            refreshed: [.inbox: [family, project]]
        )
        let store = ChatListStore(
            accountID: accountID,
            repository: repository
        )
        store.start()
        await store.waitForCurrentLoad()

        store.searchQuery = "проект сборка"
        XCTAssertEqual(store.visibleChats.map(\.chatID), [ChatID("project-42")])

        store.searchQuery = "PROJECT-42"
        XCTAssertEqual(store.visibleChats.map(\.chatID), [ChatID("project-42")])
    }

    func testArchiveScopeLoadsArchivedRowsWithoutMutatingThem() async {
        let accountID = AccountID("account")
        let inbox = makeChat(
            accountID: accountID,
            id: "inbox",
            title: "Входящий"
        )
        let archived = makeChat(
            accountID: accountID,
            id: "archived",
            title: "Архивный",
            archived: true
        )
        let repository = StubChatListRepository(
            cached: [:],
            refreshed: [.inbox: [inbox], .archive: [archived]]
        )
        let store = ChatListStore(
            accountID: accountID,
            repository: repository
        )
        store.start()
        await store.waitForCurrentLoad()

        store.selectScope(.archive)
        await store.waitForCurrentLoad()

        XCTAssertEqual(store.scope, .archive)
        XCTAssertEqual(store.chats.map(\.chatID), [ChatID("archived")])
        XCTAssertTrue(store.chats.allSatisfy(\.isArchived))
        guard case .enabled = store.mutationAvailability(
            .archive,
            for: archived
        ) else {
            return XCTFail("Verified legacy mutation must be enabled")
        }

        store.apply(.archive, to: archived)
        await store.waitForMutation(archived.chatID)
        XCTAssertTrue(store.chats.isEmpty)
    }

    func testInboxUsesBoundedRealArchiveProjectionWithoutDuplicateRefresh() async {
        let accountID = AccountID("account")
        let inbox = makeChat(
            accountID: accountID,
            id: "inbox",
            title: "Входящий"
        )
        let archived = (0..<4).map { index in
            makeChat(
                accountID: accountID,
                id: "archived-\(index)",
                title: "Архив \(index)",
                date: Date(timeIntervalSince1970: TimeInterval(index)),
                archived: true
            )
        }
        let repository = StubChatListRepository(
            cached: [.archive: archived],
            refreshed: [.inbox: [inbox]]
        )
        let store = ChatListStore(
            accountID: accountID,
            repository: repository
        )

        store.start()
        await store.waitForCurrentLoad()

        XCTAssertEqual(store.archivedChatsPreview.count, 3)
        XCTAssertTrue(store.archivedChatsPreview.allSatisfy(\.isArchived))
        let refreshScopes = await repository.recordedRefreshScopes()
        XCTAssertEqual(
            refreshScopes,
            [.inbox],
            "Archive discovery must reuse the authoritative account snapshot, not issue a second refresh"
        )
    }

    func testRejectedArchiveMutationRemovesOptimisticArchiveProjection() async {
        let accountID = AccountID("account")
        let inbox = makeChat(
            accountID: accountID,
            id: "inbox",
            title: "Входящий"
        )
        let repository = StubChatListRepository(
            cached: [:],
            refreshed: [.inbox: [inbox]],
            applyError: .offline
        )
        let store = ChatListStore(
            accountID: accountID,
            repository: repository
        )
        store.start()
        await store.waitForCurrentLoad()

        store.apply(.archive, to: inbox)
        XCTAssertEqual(store.archivedChatsPreview.map(\.chatID), [inbox.chatID])
        await store.waitForMutation(inbox.chatID)

        XCTAssertTrue(store.archivedChatsPreview.isEmpty)
        XCTAssertEqual(store.chats.map(\.chatID), [inbox.chatID])
        XCTAssertFalse(store.chats[0].isArchived)
    }
}

final class ChatListWireDecoderTests: XCTestCase {
    func testForwardCandidatesRequireServerNamesAndMembershipWithoutChangingRegularChatList() throws {
        func row(_ n: Int, _ fields: [String: String]) -> [String: String] {
            ["id": String(format: "ABCDEF00-0000-4000-8000-%012d", n)].merging(fields) { _, rhs in rhs }
        }
        let allowed = row(1, ["name": "Чат", "type": "personal"])
        let rows = [allowed, row(2, ["type": "personal"]), row(3, ["type": "group", "title": "Missing role"]),
                    row(4, ["type": "group", "title": "Hidden", "my_role": "owner", "is_hidden": "true"]),
                    row(5, ["type": "group", "title": "Ordinary", "my_role": "member"])]
        let account = AccountID("owner"), decoder = ChatListWireDecoder()
        let data = try JSONSerialization.data(withJSONObject: rows)
        XCTAssertEqual(try decoder.decode(data, accountID: account).count, 5)
        XCTAssertEqual(try decoder.decodeForwardCandidates(data, accountID: account).map(\.title), ["Чат", "Ordinary"])
        var duplicate = allowed
        duplicate["id"] = allowed["id"]?.lowercased()
        duplicate["is_hidden"] = "true"
        XCTAssertThrowsError(try decoder.decodeForwardCandidates(JSONSerialization.data(withJSONObject: rows + [duplicate]), accountID: account))
    }

    func testClosedBackendChatIsCanonicalSecretAndCannotFallThrough() throws {
        let chats = try ChatListWireDecoder().decode(
            Data(
                #"[{"id":"closed-1","type":"closed","title":"Private"}]"#.utf8
            ),
            accountID: AccountID("account")
        )

        XCTAssertEqual(chats.count, 1)
        XCTAssertEqual(chats.first?.kind, .secret)
    }

    func testDecoderAcceptsLegacyEnvelopeAndAliases() throws {
        let data = Data(
            """
            {
              "data": {
                "chats": [
                  {
                    "id": "chat-1",
                    "type": "group",
                    "name": "Команда",
                    "avatar_url": "/static/team.png",
                    "last_message": {
                      "text": "Готово",
                      "created_at": "2026-07-15T10:15:30.123Z"
                    },
                    "unread": "4",
                    "mentions": 2,
                    "is_muted": true,
                    "is_archived": false,
                    "is_pinned": true,
                    "my_role": "admin",
                    "version": 7
                  }
                ]
              }
            }
            """.utf8
        )
        let decoder = ChatListWireDecoder(
            mediaBaseURL: URL(string: "https://api.nexus-corp.ru/api")
        )

        let chats = try decoder.decode(data, accountID: AccountID("account"))

        XCTAssertEqual(chats.count, 1)
        XCTAssertEqual(chats[0].chatID, ChatID("chat-1"))
        XCTAssertEqual(chats[0].kind, .group)
        XCTAssertEqual(chats[0].title, "Команда")
        XCTAssertEqual(chats[0].subtitle, "Готово")
        XCTAssertEqual(chats[0].unreadCount, 4)
        XCTAssertEqual(chats[0].mentionCount, 2)
        XCTAssertTrue(chats[0].isMuted)
        XCTAssertTrue(chats[0].isPinned)
        XCTAssertEqual(chats[0].role, .admin)
        XCTAssertEqual(chats[0].version, 7)
        XCTAssertEqual(
            chats[0].avatarURL?.absoluteString,
            "https://api.nexus-corp.ru/static/team.png"
        )
    }

    func testSingleDecoderAndPersonalChatCreateContract() async throws {
        let response = HTTPResponse(
            statusCode: 201,
            headers: [:],
            body: Data(
                """
                {"data":{"chat":{"id":"personal-1","type":"personal","title":"Аня"}}}
                """.utf8
            )
        )
        let client = RecordingChatClient(responses: [response])
        let service = LivePersonalChatService(client: client)

        let chat = try await service.findOrCreate(
            peerID: "peer-1",
            accountID: AccountID("account-1")
        )

        XCTAssertEqual(chat.chatID, ChatID("personal-1"))
        XCTAssertEqual(chat.kind, .personal)
        let requests = await client.requests
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(requests[0].method, .post)
        XCTAssertEqual(requests[0].path, "/chats/")
        XCTAssertEqual(requests[0].expectedAccountID, AccountID("account-1"))
        XCTAssertTrue(requests[0].requiresCurrentCredentialOnResponse)
        let body = try XCTUnwrap(requests[0].body)
        let json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: body) as? [String: Any]
        )
        XCTAssertEqual(json["type"] as? String, "personal")
        XCTAssertEqual(json["participant_ids"] as? [String], ["peer-1"])
    }

    func testContactCreationAndConflictNeverOpenAGroup() async throws {
        for status in [201, 409] {
            let group = HTTPResponse(statusCode: status == 409 ? 200 : 201, headers: [:],
                                     body: Data(#"{"id":"other","type":"group","title":"Same name"}"#.utf8))
            let responses = status == 409 ? [HTTPResponse(statusCode: 409, headers: [:], body: Data()), group] : [group]
            let client = RecordingChatClient(responses: responses)
            do {
                _ = try await LivePersonalChatService(client: client).findOrCreate(peerID: "person", accountID: AccountID("self"))
                XCTFail("An unrelated group opened as a contact conversation")
            } catch let error as PersonalChatContractError {
                XCTAssertEqual(error, .unavailable)
            }
        }
    }

    func testPersonalChatConflictUsesAuthoritativeByUserRow() async throws {
        let conflict = HTTPResponse(statusCode: 409, headers: [:], body: Data())
        let existing = HTTPResponse(
            statusCode: 200,
            headers: [:],
            body: Data(
                """
                {"id":"existing-1","type":"personal","name":"Existing"}
                """.utf8
            )
        )
        let client = RecordingChatClient(responses: [conflict, existing])
        let service = LivePersonalChatService(client: client)

        let chat = try await service.findOrCreate(
            peerID: "peer/unsafe",
            accountID: AccountID("account-1")
        )

        XCTAssertEqual(chat.chatID, ChatID("existing-1"))
        let requests = await client.requests
        XCTAssertTrue(requests.allSatisfy { $0.requiresCurrentCredentialOnResponse && $0.expectedAccountID == AccountID("account-1") })
        XCTAssertEqual(requests.map(\.path), [
            "/chats/", "/chats/by-user/peer%2Funsafe",
        ])
    }
}

private actor RecordingChatClient: NexusHTTPClient {
    private(set) var requests: [APIRequest] = []
    private var responses: [HTTPResponse]

    init(responses: [HTTPResponse]) { self.responses = responses }

    func send(_ request: APIRequest) async throws -> HTTPResponse {
        requests.append(request)
        guard !responses.isEmpty else { throw StubFailure.offline }
        return responses.removeFirst()
    }
}

private enum StubFailure: CustomNSError, LocalizedError, Sendable {
    case offline

    static var errorDomain: String { NSURLErrorDomain }

    var errorCode: Int { URLError.notConnectedToInternet.rawValue }

    var errorUserInfo: [String: Any] {
        [NSLocalizedDescriptionKey: errorDescription ?? ""]
    }

    var errorDescription: String? {
        "GET https://internal.nexus.test/chats?access_token=secret failed"
    }
}

private actor StubChatListRepository: ChatListRepository {
    private let cachedValues: [ChatListScope: [ChatSummary]]
    private let refreshedValues: [ChatListScope: [ChatSummary]]
    private let refreshError: StubFailure?
    private let refreshDelay: Duration?
    private let applyError: StubFailure?
    private var mutationCount = 0
    private var refreshScopes: [ChatListScope] = []

    init(
        cached: [ChatListScope: [ChatSummary]],
        refreshed: [ChatListScope: [ChatSummary]],
        refreshError: StubFailure? = nil,
        refreshDelay: Duration? = nil,
        applyError: StubFailure? = nil
    ) {
        cachedValues = cached
        refreshedValues = refreshed
        self.refreshError = refreshError
        self.refreshDelay = refreshDelay
        self.applyError = applyError
    }

    func cachedChats(
        accountID: AccountID,
        scope: ChatListScope,
        limit: Int
    ) -> [ChatSummary] {
        _ = accountID
        return Array((cachedValues[scope] ?? []).prefix(limit))
    }

    func refreshChats(
        accountID: AccountID,
        scope: ChatListScope,
        limit: Int
    ) async throws -> [ChatSummary] {
        _ = accountID
        refreshScopes.append(scope)
        if let refreshDelay {
            try await Task.sleep(for: refreshDelay)
        }
        if let refreshError { throw refreshError }
        return Array((refreshedValues[scope] ?? []).prefix(limit))
    }

    func recordedRefreshScopes() -> [ChatListScope] { refreshScopes }

    func apply(
        _ mutation: ChatListMutation,
        to chat: ChatSummary
    ) throws -> ChatSummary {
        if let applyError { throw applyError }
        mutationCount += 1
        var updated = chat
        switch mutation {
        case .archive: updated.isArchived.toggle()
        case .pin: updated.isPinned.toggle()
        case .mute: updated.isMuted.toggle()
        case .unread: updated.unreadCount = chat.unreadCount > 0 ? 0 : 1
        }
        return updated
    }

}

private func makeChat(
    accountID: AccountID,
    id: String,
    title: String,
    subtitle: String? = nil,
    date: Date? = nil,
    unread: Int = 0,
    archived: Bool = false,
    pinned: Bool = false
) -> ChatSummary {
    ChatSummary(
        accountID: accountID,
        chatID: ChatID(id),
        kind: .personal,
        title: title,
        subtitle: subtitle,
        lastMessageAt: date,
        unreadCount: unread,
        isArchived: archived,
        isPinned: pinned
    )
}
