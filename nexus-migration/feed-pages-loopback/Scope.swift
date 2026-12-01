import Foundation
import NexusCore
import NexusDomain
import NexusNetworking
import NexusSecurity
@testable import NexusAppFeature
@testable import NexusFeed

private struct Failure: Error { let message: String }
private func check(_ result: Bool, _ message: String) throws {
    guard result else { throw Failure(message: message) }
}

@main struct ScopeProbe {
    @MainActor static func main() async throws {
        let args = CommandLine.arguments
        let a = AccountID("10000000-0000-4000-8000-000000000001")
        let b = AccountID("10000000-0000-4000-8000-000000000002")
        guard args.count == 3, let port = UInt16(args[1]), port != 0,
              let tokenA = ProcessInfo.processInfo.environment["FEED_PAGES_A"],
              let tokenB = ProcessInfo.processInfo.environment["FEED_PAGES_B"], tokenA != tokenB
        else { throw Failure(message: "missing fixture input") }
        let directory = URL(fileURLWithPath: args[2], isDirectory: true)
        let url = URL(string: "http://127.0.0.1:\(port)/api")!
        let environment = try AppEnvironment(restBaseURL: url, realtimeURL: url, callSignalingURL: url, isProduction: false)
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.connectionProxyDictionary = [:]
        config.timeoutIntervalForResource = 10
        let vault = InMemoryCredentialVault(tokens: [a: .init(accessToken: tokenA, refreshToken: UUID().uuidString),
                                                      b: .init(accessToken: tokenB, refreshToken: UUID().uuidString)], activeAccountID: a)
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let client = LiveAPIClient(environment: environment, session: session, vault: vault)
        func store(_ account: AccountID) -> NexusFeedStore {
            let context = FeedContext(accountID: account.rawValue, userID: account.rawValue, displayName: "Reader")
            return NexusFeedStore(repository: ServerFeedRepository(context: context, client: AccountScopedHTTPClient(base: client, accountID: account)),
                                  pageSize: 1)
        }
        let old = store(a), new = store(b)
        let query = FeedQuery(tag: "orbit"), window = NexusFeedStore.PostWindow()
        let oldID = "20000000-0000-4000-8000-000000000001", lateID = "20000000-0000-4000-8000-000000000003"
        let newID = "20000000-0000-4000-8000-000000000006"
        await window.open(in: old, query: query)
        try check(window.posts(in: old, query: query).map(\.id) == [oldID], "account A initial window")
        await window.advance(in: old, query: query)
        try check(window.next(in: old, query: query) == .retry && window.posts(in: old, query: query).map(\.id) == [oldID], "503 retry")
        let pending = Task { await window.advance(in: old, query: query) }
        let deadline = ContinuousClock.now.advanced(by: .seconds(8))
        while !FileManager.default.fileExists(atPath: directory.appendingPathComponent("held").path) {
            guard ContinuousClock.now < deadline else { throw Failure(message: "A continuation never reached the socket") }
            try await Task.sleep(for: .milliseconds(10))
        }
        let barrier = old.beginRevocationBarrier()
        await vault.setActiveAccountID(b)
        await window.open(in: new, query: query)
        try check(window.posts(in: new, query: query).map(\.id) == [newID], "B window")
        try Data().write(to: directory.appendingPathComponent("published"))
        await pending.value
        await barrier.value
        try check(old.isRevoked && old.post(id: oldID) == nil && old.post(id: lateID) == nil, "revoked cache")
        try check(window.posts(in: old, query: query).isEmpty && new.post(id: oldID) == nil && new.post(id: lateID) == nil, "cross-account cache")
        try check(window.posts(in: new, query: query).map(\.title) == ["B private"] && window.finished(in: new, query: query), "B current projection")
        await new.beginRevocationBarrier().value
        print("PASS A retry then revoked, B private page only")
    }
}
