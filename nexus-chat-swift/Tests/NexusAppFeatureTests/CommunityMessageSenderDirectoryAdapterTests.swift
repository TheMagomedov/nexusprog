import Foundation
import NexusCommunities
import NexusDomain
import NexusMessaging
import NexusNetworking
import Testing
@testable import NexusAppFeature

@Suite("Community message sender directory adapter", .serialized)
struct CommunityMessageSenderDirectoryAdapterTests {
    @Test("Concurrent loads use one bulk member request and retain the cache")
    func coalescesBulkLoadAndCachesResult() async throws {
        let client = CountingDelayedHTTPClient(
            response: HTTPResponse(
                statusCode: 200,
                headers: [:],
                body: Data(
                    """
                    {"members":[
                      {"user_id":"owner","display_name":" Анна ","avatar_url":"https://cdn.nexus.test/a.jpg","role":"owner","custom_title":" Основатель "},
                      {"user_id":"member","username":"alex","avatar_url":"file:///private/avatar.jpg","role":"member"}
                    ]}
                    """.utf8
                )
            )
        )
        let api = LiveNexusCommunitiesAPI(client: client)
        let adapter = CommunityMessageSenderDirectoryAdapter(
            api: api,
            communityID: "group/id"
        )

        async let first = adapter.loadPresentations()
        async let second = adapter.loadPresentations()
        let (firstValue, secondValue) = try await (first, second)
        let cachedValue = try await adapter.loadPresentations()

        #expect(firstValue == secondValue)
        #expect(cachedValue == firstValue)
        #expect(await client.requestCount() == 1)
        #expect(await client.paths() == ["/chats/group%2Fid/members"])

        let owner = try #require(firstValue[UserID("owner")])
        #expect(owner.displayName == "Анна")
        #expect(owner.role == .owner)
        #expect(owner.customTitle == "Основатель")
        #expect(owner.avatarURL?.absoluteString == "https://cdn.nexus.test/a.jpg")

        let member = try #require(firstValue[UserID("member")])
        #expect(member.displayName == "alex")
        #expect(member.role == .member)
        #expect(member.avatarURL == nil)
    }

    @Test("Invalidation performs one new bulk request")
    func invalidationReloadsBulkDirectory() async throws {
        let client = CountingDelayedHTTPClient(
            response: HTTPResponse(
                statusCode: 200,
                headers: [:],
                body: Data(#"{"members":[{"user_id":"peer","display_name":"Peer"}]}"#.utf8)
            )
        )
        let adapter = CommunityMessageSenderDirectoryAdapter(
            api: LiveNexusCommunitiesAPI(client: client),
            communityID: "group"
        )

        _ = try await adapter.loadPresentations()
        _ = try await adapter.loadPresentations()
        #expect(await client.requestCount() == 1)

        await adapter.invalidate()
        _ = try await adapter.loadPresentations()
        #expect(await client.requestCount() == 2)
        #expect(await client.paths() == [
            "/chats/group/members",
            "/chats/group/members",
        ])
    }
}

private actor CountingDelayedHTTPClient: NexusHTTPClient {
    private let response: HTTPResponse
    private var requests: [APIRequest] = []

    init(response: HTTPResponse) {
        self.response = response
    }

    func send(_ request: APIRequest) async throws -> HTTPResponse {
        requests.append(request)
        // Keep the request suspended long enough for the second adapter caller
        // to observe the same in-flight task. No synthetic production result is
        // involved: this client exists only in the test target.
        try await Task.sleep(for: .milliseconds(25))
        return response
    }

    func requestCount() -> Int { requests.count }
    func paths() -> [String] { requests.map(\.path) }
}
