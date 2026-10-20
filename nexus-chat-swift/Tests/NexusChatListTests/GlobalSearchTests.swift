import Foundation
@testable import NexusChatList
import NexusDomain
import NexusNetworking
import XCTest

final class GlobalSearchRemoteTests: XCTestCase {
    func testExactLegacyRequestIsAccountGatedAndBounded() async throws {
        let client = GlobalSearchRecordingClient(
            responses: [
                HTTPResponse(
                    statusCode: 200,
                    headers: [:],
                    body: Data(
                        """
                        {
                          "messages": [{
                            "id": "message-7",
                            "chat_id": "chat-4",
                            "chat_title": "Проект",
                            "preview": "Nexus готов"
                          }],
                          "groups": [{"id":"group-2","title":"Команда"}],
                          "channels": [{"chat_id":"channel-3","name":"Новости"}],
                          "users": [{
                            "id":"user-5",
                            "display_name":"Анна",
                            "username":"anna"
                          }]
                        }
                        """.utf8
                    )
                ),
            ]
        )
        let remote = LiveGlobalSearchRemoteSource(client: client)
        let accountID = AccountID("account-1")

        let result = try await remote.search(
            query: "  Nexus  ",
            accountID: accountID,
            limit: 500
        )

        XCTAssertEqual(result.count, 4)
        XCTAssertEqual(
            result.messages[0].selection,
            .message(chatID: "chat-4", messageID: "message-7")
        )
        XCTAssertEqual(
            result.groups[0].selection,
            .chat(chatID: "group-2", kind: .group)
        )
        XCTAssertEqual(
            result.channels[0].selection,
            .chat(chatID: "channel-3", kind: .channel)
        )
        XCTAssertEqual(result.users[0].selection, .user(userID: "user-5"))

        let requests = await client.requests
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(requests[0].method, .get)
        XCTAssertEqual(requests[0].path, "/search")
        XCTAssertEqual(requests[0].expectedAccountID, accountID)
        XCTAssertTrue(requests[0].requiresAuthentication)
        XCTAssertNil(requests[0].body)
        XCTAssertEqual(
            requests[0].query.map(\.name),
            ["q", "type", "only_files", "only_links", "limit"]
        )
        XCTAssertEqual(
            requests[0].query.map { $0.value ?? "" },
            ["nexus", "all", "false", "false", "100"]
        )
    }

    func testVerifiedFileLinkAndDateFiltersKeepExactAccountGatedContract() async throws {
        let body = Data("{\"messages\":[{\"id\":\"m\",\"chat_id\":\"c\",\"preview\":\"file\"}],\"users\":[{\"id\":\"unexpected\",\"display_name\":\"User\"}]}".utf8)
        let client = GlobalSearchRecordingClient(responses: [
            HTTPResponse(statusCode: 200, headers: [:], body: body),
            HTTPResponse(statusCode: 200, headers: [:], body: body),
        ])
        let remote = LiveGlobalSearchRemoteSource(client: client)
        let account = AccountID("owner")
        let from = Date(timeIntervalSince1970: 1_700_000_000)
        let to = from.addingTimeInterval(86_400)
        let files = try await remote.search(query: "Nexus", accountID: account, limit: 20,
            filters: .init(content: .files, dateFrom: from, dateTo: to))
        let links = try await remote.search(query: "Nexus", accountID: account, limit: 20,
            filters: .init(content: .links))
        XCTAssertEqual(files.messages.map(\.messageID), ["m"])
        XCTAssertTrue(files.users.isEmpty)
        XCTAssertTrue(links.users.isEmpty)
        let requests = await client.requests
        let fileQuery = Dictionary(uniqueKeysWithValues: requests[0].query.map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(fileQuery, ["q": "nexus", "type": "files", "only_files": "true", "only_links": "false", "limit": "20", "date_from": from.ISO8601Format(), "date_to": to.ISO8601Format()])
        let linkQuery = Dictionary(uniqueKeysWithValues: requests[1].query.map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(linkQuery, ["q": "nexus", "type": "links", "only_files": "false", "only_links": "true", "limit": "20"])
        XCTAssertTrue(requests.allSatisfy { $0.expectedAccountID == account && $0.path == "/search" })
        XCTAssertFalse(requests.contains { $0.query.contains { $0.name == "chat_id" } })
    }

    func testInvalidDateRangeAndUnsupportedAdapterFailBeforeNetwork() async {
        let client = GlobalSearchRecordingClient(responses: [])
        let remote = LiveGlobalSearchRemoteSource(client: client)
        do {
            _ = try await remote.search(query: "Nexus", accountID: AccountID("account"), limit: 10,
                filters: .init(dateFrom: Date(timeIntervalSince1970: 200), dateTo: Date(timeIntervalSince1970: 100)))
            XCTFail("Reversed dates must not silently drop the filter on the server")
        } catch { XCTAssertEqual(error as? GlobalSearchContractError, .invalidFilters) }
        do {
            _ = try await MergeGlobalSearchSource().search(query: "Nexus", accountID: AccountID("account"), limit: 10,
                filters: .init(content: .files))
            XCTFail("Old adapters may not pass unfiltered rows off as files")
        } catch { XCTAssertEqual(error as? GlobalSearchContractError, .unsupportedFilters) }
        let requests = await client.requests
        XCTAssertTrue(requests.isEmpty)
    }

    func testRelativeSearchPeriodResolvesStableCalendarBoundaries() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 31, hour: 12))!
        let month = ChatListSearchPeriod.month.filters(content: .links, now: now, calendar: calendar)
        XCTAssertEqual(month.dateFrom, calendar.date(from: DateComponents(year: 2026, month: 2, day: 28, hour: 12)))
        XCTAssertEqual(month.dateTo, now)
        XCTAssertEqual(month.content, .links)
        XCTAssertTrue(month.isMessageOnly)
        XCTAssertEqual(ChatListSearchPeriod.anytime.filters(content: .files, now: now, calendar: calendar), .init(content: .files))
    }

    func testSeparateUserSearchHasExactShapeFiltersSelfAndDeduplicates() async throws {
        let client = GlobalSearchRecordingClient(
            responses: [
                HTTPResponse(
                    statusCode: 200,
                    headers: [:],
                    body: Data(
                        """
                        {"users":[
                          {"id":"current","username":"current"},
                          {"id":"anna","username":"anna","display_name":"Анна"},
                          {"id":"anna","username":"duplicate"}
                        ]}
                        """.utf8
                    )
                ),
            ]
        )
        let remote = LiveGlobalUserSearchRemoteSource(client: client)
        let accountID = AccountID("current")

        let users = try await remote.searchUsers(
            query: "  @@ANNA  ",
            accountID: accountID,
            currentUserID: "current",
            limit: 12
        )

        XCTAssertEqual(users.map(\.userID), ["anna"])
        XCTAssertEqual(users[0].displayName, "Анна")
        let requests = await client.requests
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(requests[0].path, "/users/search")
        XCTAssertEqual(requests[0].expectedAccountID, accountID)
        XCTAssertEqual(requests[0].query.map(\.name), ["q", "limit"])
        XCTAssertEqual(
            requests[0].query.map { $0.value ?? "" },
            ["anna", "12"]
        )
    }

    func testAccountSwitchRejectsOldUserSearchAtClientGate() async {
        let oldAccount = AccountID("old-account")
        let client = AccountSwitchRejectingSearchClient(
            activeAccountID: AccountID("new-account")
        )
        let remote = LiveGlobalUserSearchRemoteSource(client: client)

        do {
            _ = try await remote.searchUsers(
                query: "anna",
                accountID: oldAccount,
                currentUserID: "old-account",
                limit: 12
            )
            XCTFail("An old account search must not cross the credential gate")
        } catch {
            XCTAssertEqual(
                error as? GlobalSearchTestFailure,
                .accountSwitched
            )
        }

        let requests = await client.requests
        XCTAssertEqual(requests.single?.expectedAccountID, oldAccount)
    }

    func testInvalidQueryFailsBeforeNetwork() async {
        let client = GlobalSearchRecordingClient(responses: [])
        let remote = LiveGlobalSearchRemoteSource(client: client)

        do {
            _ = try await remote.search(
                query: "a\u{0000}b",
                accountID: AccountID("account"),
                limit: 10
            )
            XCTFail("Control characters must fail closed")
        } catch {
            XCTAssertEqual(error as? GlobalSearchContractError, .invalidQuery)
        }

        let requests = await client.requests
        XCTAssertTrue(requests.isEmpty)
    }

    func testOpenAPIQueryLengthLimitsFailBeforeNetwork() async {
        let client = GlobalSearchRecordingClient(responses: [])
        let global = LiveGlobalSearchRemoteSource(client: client)
        let users = LiveGlobalUserSearchRemoteSource(client: client)

        do {
            _ = try await global.search(
                query: String(repeating: "a", count: 201),
                accountID: AccountID("account"),
                limit: 10
            )
            XCTFail("The global query exceeds the server maximum")
        } catch {
            XCTAssertEqual(error as? GlobalSearchContractError, .invalidQuery)
        }
        do {
            _ = try await users.searchUsers(
                query: String(repeating: "a", count: 129),
                accountID: AccountID("account"),
                currentUserID: "account",
                limit: 10
            )
            XCTFail("The user query exceeds the server maximum")
        } catch {
            XCTAssertEqual(error as? GlobalSearchContractError, .invalidQuery)
        }
        let requests = await client.requests
        XCTAssertTrue(requests.isEmpty)
    }
}

final class GlobalSearchWireDecoderTests: XCTestCase {
    func testMalformedIdentifiersAndShapesFailClosed() {
        let decoder = GlobalSearchWireDecoder()
        let values = [
            #"{"other":[]}"#,
            #"{"messages":[{"id":"message-without-chat"}]}"#,
            #"{"users":{"id":"not-an-array"}}"#,
            #"{"groups":[{"id":"bad\u0000id","title":"Bad"}]}"#,
        ]

        for value in values {
            XCTAssertThrowsError(
                try decoder.decode(Data(value.utf8), limit: 10),
                "Expected malformed payload to fail: \(value)"
            ) { error in
                XCTAssertEqual(
                    error as? GlobalSearchContractError,
                    .malformedResponse
                )
            }
        }
    }

    func testEachSectionIsBoundedWithoutInventingRows() throws {
        let messages = (0..<40).map {
            "{\"id\":\"message-\($0)\",\"chat_id\":\"chat-\($0)\"}"
        }.joined(separator: ",")
        let data = Data(
            "{\"messages\":[\(messages)],\"groups\":[],\"channels\":[],\"users\":[]}"
                .utf8
        )

        let result = try GlobalSearchWireDecoder().decode(data, limit: 7)

        XCTAssertEqual(result.messages.count, 7)
        XCTAssertEqual(result.messages.last?.messageID, "message-6")
        XCTAssertTrue(result.groups.isEmpty)
        XCTAssertTrue(result.channels.isEmpty)
        XCTAssertTrue(result.users.isEmpty)
    }

    func testDedicatedUserEnvelopeRequiresStrictIdentifiers() {
        let decoder = GlobalSearchWireDecoder()
        XCTAssertThrowsError(
            try decoder.decodeUsers(
                Data(#"{"users":[{"username":"missing-id"}]}"#.utf8),
                limit: 12
            )
        ) { error in
            XCTAssertEqual(
                error as? GlobalSearchContractError,
                .malformedResponse
            )
        }
    }

    func testAvatarURLsUpgradeHTTPAndRejectUnsafeSchemes() throws {
        let users = try GlobalSearchWireDecoder().decodeUsers(
            Data(
                #"{"users":[{"id":"http","avatar_url":"http://cdn.nexus-corp.ru:80/avatar.jpg"},{"id":"https","avatar_url":"https://cdn.nexus-corp.ru/avatar.jpg"},{"id":"file","avatar_url":"file:///tmp/avatar.jpg"},{"id":"userinfo","avatar_url":"http://user:secret@cdn.nexus-corp.ru/avatar.jpg"}]}"#.utf8
            ),
            limit: 12
        )

        XCTAssertEqual(
            users[0].avatarURL?.absoluteString,
            "https://cdn.nexus-corp.ru/avatar.jpg"
        )
        XCTAssertEqual(
            users[1].avatarURL?.absoluteString,
            "https://cdn.nexus-corp.ru/avatar.jpg"
        )
        XCTAssertNil(users[2].avatarURL)
        XCTAssertNil(users[3].avatarURL)
    }
}

@MainActor
final class GlobalSearchStoreTests: XCTestCase {
    func testStaleGenerationCannotReplaceLatestQuery() async throws {
        let remote = DelayedGlobalSearchSource()
        let users = DelayedGlobalUserSearchSource()
        let store = ChatListStore(
            accountID: AccountID("account"),
            repository: EmptyGlobalSearchRepository(),
            globalSearch: remote,
            globalUserSearch: users,
            globalSearchDebounce: .zero
        )

        store.searchQuery = "alpha"
        try await Task.sleep(for: .milliseconds(5))
        store.searchQuery = "beta"
        await store.waitForCurrentGlobalSearch()
        try await Task.sleep(for: .milliseconds(130))

        XCTAssertEqual(
            store.globalSearchResults.messages.map(\.title),
            ["beta"]
        )
        XCTAssertEqual(
            store.globalSearchResults.users.map(\.userID),
            ["user-beta"]
        )
        XCTAssertFalse(store.isGlobalSearchLoading)
    }

    func testChangingFilterRejectsStaleResultAndDoesNotSearchPeople() async {
        let remote = SuspendedFilteredSearchSource()
        let users = CountingFilteredUserSource()
        let store = ChatListStore(accountID: AccountID("account"), repository: EmptyGlobalSearchRepository(),
            globalSearch: remote, globalUserSearch: users, globalSearchDebounce: .zero)
        store.searchQuery = "nexus"
        await remote.waitForAllRequest()
        store.globalSearchFilters = .init(content: .files)
        await store.waitForCurrentGlobalSearch()
        XCTAssertEqual(store.globalSearchResults.messages.map(\.messageID), ["files"])
        XCTAssertTrue(store.globalSearchResults.users.isEmpty)
        await remote.releaseAll()
        try? await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(store.globalSearchResults.messages.map(\.messageID), ["files"])
        XCTAssertTrue(store.globalSearchResults.users.isEmpty)
        let userRequests = await users.callCount
        XCTAssertEqual(userRequests, 1, "Only the initial unfiltered request may query people")
    }

    func testFilteredCacheFallbackNeverMixesContentOrDateRanges() async {
        func response(_ id: String) -> HTTPResponse {
            HTTPResponse(statusCode: 200, headers: [:], body: Data("{\"messages\":[{\"id\":\"\(id)\",\"chat_id\":\"chat\",\"preview\":\"Nexus\"}]}".utf8))
        }
        let failure = HTTPResponse(statusCode: 503, headers: [:], body: Data())
        let client = GlobalSearchRecordingClient(responses: [response("all"), response("files"), failure, failure, failure, failure])
        let store = ChatListStore(accountID: AccountID("account"), repository: EmptyGlobalSearchRepository(),
            globalSearch: LiveGlobalSearchRemoteSource(client: client), globalSearchDebounce: .zero)
        store.searchQuery = "Nexus"
        await store.waitForCurrentGlobalSearch()
        store.globalSearchFilters = .init(content: .files)
        XCTAssertTrue(store.globalSearchResults.isEmpty, "Unfiltered cache must not flash under Files")
        await store.waitForCurrentGlobalSearch()
        store.retryGlobalSearch()
        await store.waitForCurrentGlobalSearch()
        XCTAssertEqual(store.globalSearchResults.messages.map(\.messageID), ["files"])
        XCTAssertTrue(store.isShowingCachedSearchFallback)
        store.globalSearchFilters = .init(content: .links)
        await store.waitForCurrentGlobalSearch()
        XCTAssertTrue(store.globalSearchResults.isEmpty)
        XCTAssertFalse(store.isShowingCachedSearchFallback)
        store.globalSearchFilters = .init(content: .files, dateFrom: Date(timeIntervalSince1970: 10))
        await store.waitForCurrentGlobalSearch()
        XCTAssertTrue(store.globalSearchResults.isEmpty, "A date-filtered search may not reuse unbounded files")
        store.globalSearchFilters = .all
        await store.waitForCurrentGlobalSearch()
        XCTAssertEqual(store.globalSearchResults.messages.map(\.messageID), ["all"])
        XCTAssertTrue(store.isShowingCachedSearchFallback)
    }

    func testDedicatedAndGlobalUsersMergeWithDedicatedPriority() async {
        let store = ChatListStore(
            accountID: AccountID("current"),
            repository: EmptyGlobalSearchRepository(),
            globalSearch: MergeGlobalSearchSource(),
            globalUserSearch: MergeGlobalUserSearchSource(),
            globalSearchDebounce: .zero
        )

        store.searchQuery = "anna"
        await store.waitForCurrentGlobalSearch()

        XCTAssertEqual(
            store.globalSearchResults.users.map(\.userID),
            ["shared", "dedicated", "global"]
        )
        XCTAssertEqual(
            store.globalSearchResults.users.first?.displayName,
            "Dedicated version"
        )
        XCTAssertFalse(
            store.globalSearchResults.users.contains { $0.userID == "current" }
        )
    }

    func testFailedRetryKeepsCachedRemoteResultsAndLocalChats() async {
        let accountID = AccountID("account")
        let chat = ChatSummary(
            accountID: accountID,
            chatID: ChatID("local-chat"),
            kind: .personal,
            title: "Локальный Nexus"
        )
        let repository = CachedGlobalSearchRepository(chat: chat)
        let remote = CachedThenFailingGlobalSearchSource()
        let store = ChatListStore(
            accountID: accountID,
            repository: repository,
            globalSearch: remote,
            globalSearchDebounce: .zero
        )
        store.start()
        await store.waitForCurrentLoad()
        store.searchQuery = "Nexus"
        await store.waitForCurrentGlobalSearch()
        XCTAssertEqual(store.globalSearchResults.messages.count, 1)

        store.retryGlobalSearch()
        await store.waitForCurrentGlobalSearch()

        XCTAssertEqual(store.visibleChats.map(\.chatID), [ChatID("local-chat")])
        XCTAssertEqual(store.globalSearchResults.messages.count, 1)
        XCTAssertTrue(store.isShowingCachedSearchFallback)
        XCTAssertNotNil(store.globalSearchErrorMessage)
    }
}

private actor GlobalSearchRecordingClient: NexusHTTPClient {
    private(set) var requests: [APIRequest] = []
    private var responses: [HTTPResponse]

    init(responses: [HTTPResponse]) { self.responses = responses }

    func send(_ request: APIRequest) async throws -> HTTPResponse {
        requests.append(request)
        guard !responses.isEmpty else { throw GlobalSearchTestFailure.offline }
        return responses.removeFirst()
    }
}

private actor AccountSwitchRejectingSearchClient: NexusHTTPClient {
    private(set) var requests: [APIRequest] = []
    private let activeAccountID: AccountID

    init(activeAccountID: AccountID) {
        self.activeAccountID = activeAccountID
    }

    func send(_ request: APIRequest) async throws -> HTTPResponse {
        requests.append(request)
        guard request.expectedAccountID == activeAccountID else {
            throw GlobalSearchTestFailure.accountSwitched
        }
        return HTTPResponse(statusCode: 200, headers: [:], body: Data("[]".utf8))
    }
}

private actor DelayedGlobalSearchSource: GlobalSearchRemoteSource {
    func search(
        query: String,
        accountID: AccountID,
        limit: Int
    ) async throws -> GlobalSearchResults {
        _ = accountID
        _ = limit
        if query == "alpha" {
            try? await Task.sleep(for: .milliseconds(100))
        } else {
            try? await Task.sleep(for: .milliseconds(2))
        }
        return GlobalSearchResults(
            messages: [
                GlobalSearchMessageResult(
                    messageID: "message-\(query)",
                    chatID: "chat-\(query)",
                    title: query
                ),
            ]
        )
    }
}

private actor DelayedGlobalUserSearchSource: GlobalUserSearchRemoteSource {
    func searchUsers(
        query: String,
        accountID: AccountID,
        currentUserID: String,
        limit: Int
    ) async throws -> [GlobalSearchUserResult] {
        _ = accountID
        _ = currentUserID
        _ = limit
        if query == "alpha" {
            try? await Task.sleep(for: .milliseconds(100))
        } else {
            try? await Task.sleep(for: .milliseconds(2))
        }
        return [
            GlobalSearchUserResult(
                userID: "user-\(query)",
                displayName: query
            ),
        ]
    }
}

private actor MergeGlobalSearchSource: GlobalSearchRemoteSource {
    func search(
        query: String,
        accountID: AccountID,
        limit: Int
    ) async throws -> GlobalSearchResults {
        _ = query
        _ = accountID
        _ = limit
        return GlobalSearchResults(users: [
            GlobalSearchUserResult(
                userID: "shared",
                displayName: "Global version"
            ),
            GlobalSearchUserResult(userID: "global", displayName: "Global"),
            GlobalSearchUserResult(userID: "current", displayName: "Self"),
        ])
    }
}

private actor MergeGlobalUserSearchSource: GlobalUserSearchRemoteSource {
    func searchUsers(
        query: String,
        accountID: AccountID,
        currentUserID: String,
        limit: Int
    ) async throws -> [GlobalSearchUserResult] {
        _ = query
        _ = accountID
        _ = currentUserID
        _ = limit
        return [
            GlobalSearchUserResult(
                userID: "shared",
                displayName: "Dedicated version"
            ),
            GlobalSearchUserResult(
                userID: "dedicated",
                displayName: "Dedicated"
            ),
            GlobalSearchUserResult(userID: "current", displayName: "Self"),
        ]
    }
}

private actor CachedThenFailingGlobalSearchSource: GlobalSearchRemoteSource {
    private var callCount = 0

    func search(
        query: String,
        accountID: AccountID,
        limit: Int
    ) async throws -> GlobalSearchResults {
        _ = query
        _ = accountID
        _ = limit
        callCount += 1
        guard callCount == 1 else { throw GlobalSearchTestFailure.offline }
        return GlobalSearchResults(
            messages: [
                GlobalSearchMessageResult(
                    messageID: "message-1",
                    chatID: "local-chat",
                    title: "Nexus"
                ),
            ]
        )
    }
}

private actor EmptyGlobalSearchRepository: ChatListRepository {
    func cachedChats(
        accountID: AccountID,
        scope: ChatListScope,
        limit: Int
    ) -> [ChatSummary] { [] }

    func refreshChats(
        accountID: AccountID,
        scope: ChatListScope,
        limit: Int
    ) -> [ChatSummary] { [] }

    func apply(
        _ mutation: ChatListMutation,
        to chat: ChatSummary
    ) -> ChatSummary { chat }
}

private actor CachedGlobalSearchRepository: ChatListRepository {
    let chat: ChatSummary

    init(chat: ChatSummary) { self.chat = chat }

    func cachedChats(
        accountID: AccountID,
        scope: ChatListScope,
        limit: Int
    ) -> [ChatSummary] { [chat] }

    func refreshChats(
        accountID: AccountID,
        scope: ChatListScope,
        limit: Int
    ) throws -> [ChatSummary] {
        throw GlobalSearchTestFailure.offline
    }

    func apply(
        _ mutation: ChatListMutation,
        to chat: ChatSummary
    ) -> ChatSummary { chat }
}

private enum GlobalSearchTestFailure: Error, Equatable, Sendable {
    case offline
    case accountSwitched
}

private extension Array {
    var single: Element? { count == 1 ? self[0] : nil }
}

private actor SuspendedFilteredSearchSource: GlobalSearchRemoteSource {
    nonisolated var supportsAdvancedFilters: Bool { true }
    private var allGate: CheckedContinuation<Void, Never>?
    private var entered: CheckedContinuation<Void, Never>?

    func search(query: String, accountID: AccountID, limit: Int) async throws -> GlobalSearchResults {
        try await search(query: query, accountID: accountID, limit: limit, filters: .all)
    }

    func search(query: String, accountID: AccountID, limit: Int, filters: GlobalSearchFilters) async throws -> GlobalSearchResults {
        if filters == .all {
            await withCheckedContinuation { continuation in
                allGate = continuation
                entered?.resume()
                entered = nil
            }
        }
        return GlobalSearchResults(messages: [.init(messageID: filters.content.rawValue, chatID: "chat", title: "Result")],
            users: [.init(userID: "unexpected", displayName: "Unexpected unfiltered user")])
    }

    func waitForAllRequest() async {
        guard allGate == nil else { return }
        await withCheckedContinuation { entered = $0 }
    }
    func releaseAll() { allGate?.resume(); allGate = nil }
}

private actor CountingFilteredUserSource: GlobalUserSearchRemoteSource {
    private(set) var callCount = 0
    func searchUsers(query: String, accountID: AccountID, currentUserID: String, limit: Int) -> [GlobalSearchUserResult] {
        callCount += 1
        return [.init(userID: "person", displayName: "Person")]
    }
}
