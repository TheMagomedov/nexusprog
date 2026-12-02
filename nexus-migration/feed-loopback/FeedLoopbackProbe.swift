import Foundation
import NexusCore
import NexusDomain
import NexusFeed
import NexusNetworking
import NexusSecurity
@testable import NexusServerFeed

private struct Failure: Error { let label: String }
private func check(_ fact: Bool, _ label: String) throws {
    guard fact else { throw Failure(label: label) }
}

@main struct FeedLoopbackProbe {
    static let a = "10000000-0000-4000-8000-000000000001"
    static let b = "10000000-0000-4000-8000-000000000002"
    static let post = "20000000-0000-4000-8000-000000000001"
    static let second = "20000000-0000-4000-8000-000000000002"
    static let other = "20000000-0000-4000-8000-000000000003"
    static let comment = "30000000-0000-4000-8000-000000000001"
    static let tombstone = "30000000-0000-4000-8000-000000000002"

    static func main() async {
        do { print(try await run()) } catch {
            print("FAIL " + ((error as? Failure)?.label ?? "client runtime failed"))
            exit(1)
        }
    }

    @MainActor static func run() async throws -> String {
        let args = CommandLine.arguments
        guard args.count == 5, let port = UInt16(args[1]), port != 0,
              let tokenA = ProcessInfo.processInfo.environment["NEXUS_FEED_LOOPBACK_A"],
              let tokenB = ProcessInfo.processInfo.environment["NEXUS_FEED_LOOPBACK_B"], tokenA != tokenB
        else { throw Failure(label: "local fixture inputs") }
        let scenario = args[2], nonce = args[3], harness = URL(fileURLWithPath: args[4], isDirectory: true)
        let origin = URL(string: "http://127.0.0.1:\(port)/api")!
        let env = try AppEnvironment(restBaseURL: origin, realtimeURL: origin, callSignalingURL: origin, isProduction: false)
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil; config.httpCookieStorage = nil; config.urlCredentialStorage = nil
        config.connectionProxyDictionary = [:]; config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 10; config.timeoutIntervalForResource = 15
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let vault = InMemoryCredentialVault(tokens: [AccountID(a): TokenPair(accessToken: tokenA, refreshToken: UUID().uuidString),
                                                     AccountID(b): TokenPair(accessToken: tokenB, refreshToken: UUID().uuidString)], activeAccountID: AccountID(a))
        let http = LiveAPIClient(environment: env, session: session, vault: vault)
        func feed(_ id: String) -> NexusFeedStore {
            let repo = ServerFeedRepository(context: FeedContext(accountID: id, userID: id, displayName: "Loopback"),
                                            client: AccountScopedHTTPClient(base: http, accountID: AccountID(id)))
            return NexusFeedStore(repository: repo, pageSize: 1)
        }
        let store = feed(a)
        await store.refresh()
        var evidence: [String: Any] = ["scenario": scenario, "storage": "serverReadOnly"]
        try check(store.storageMode == .serverReadOnly, "ordinary server storage")
        switch scenario {
        case "disabled":
            try check(store.posts.isEmpty && store.errorMessage != nil && store.collections.isEmpty, "disabled feed exposed data")
            evidence["posts"] = store.posts.count
        case "switch":
            try check(store.posts.map(\.id) == [post] && store.posts.first?.title == "A-" + nonce, "old account initial content")
            let pending = Task { await store.loadPost(id: post) }
            let deadline = ContinuousClock.now.advanced(by: .seconds(8))
            while !FileManager.default.fileExists(atPath: harness.appendingPathComponent("old-request-arrived").path) {
                guard ContinuousClock.now < deadline else { throw Failure(label: "old authorized request did not reach fixture") }
                try await Task.sleep(for: .milliseconds(10))
            }
            let barrier = store.beginRevocationBarrier()
            await vault.setActiveAccountID(AccountID(b))
            let next = feed(b)
            await next.refresh()
            try check(next.posts.map(\.id) == [other] && next.posts.first?.title == "B-" + nonce, "new account fresh projection")
            try check(next.preferences.interests == [.questions] && next.preferences.serverBookmarks == [], "new account preferences")
            // Synchronization only. Both response bodies still traverse URLSession and LiveAPIClient.
            try Data().write(to: harness.appendingPathComponent("new-account-published"))
            let late = await pending.value
            await barrier.value
            try check(late == nil && store.isRevoked && store.posts.isEmpty && store.selectedPost == nil, "old late body retained")
            try check(next.posts.map(\.id) == [other] && next.selectedPost == nil, "old response contaminated new account")
            evidence["newTitle"] = next.posts[0].title; evidence["latePublished"] = late != nil
            await next.beginRevocationBarrier().value
        case "reads":
            try check(store.posts.map(\.id) == [post] && store.hasMore && store.errorMessage == nil, "ordinary first page")
            try check(store.preferences.interests == [.design] && store.preferences.serverBookmarks == [post], "account preferences")
            try check(store.collections.map(\.name) == ["collection-" + nonce], "collection projection")
            await store.loadMore()
            try check(store.posts.map(\.id) == [post, second] && !store.hasMore, "cursor page order")
            guard let detail = await store.loadPost(id: post), let media = detail.media.first else { throw Failure(label: "exact post and media") }
            try check(detail.title == "A-" + nonce && detail.body == "🪶 " + nonce && detail.author.name == "Автор-" + nonce, "wire author, title and body")
            try check(detail.serverTextEntities?.count == 1 && detail.commentCount == 7 && detail.isSaved, "rich text, total comments and viewer")
            try check(detail.comments.map(\.id) == [comment, tombstone] && detail.comments[0].body == "комментарий-" + nonce, "discussion projection")
            try check(detail.comments[0].reply == nil && detail.comments[1].isDeleted && detail.comments[1].body.isEmpty && detail.comments[1].author.name.isEmpty, "tombstone or withdrawn quote exposed content")
            try check(detail.commentContinuation != nil, "missing discussion continuation")
            let appended = await store.loadMoreComments(postID: post)
            try check(appended, "load discussion continuation")
            let discussion = store.comments(postID: post)
            try check(discussion.count == 8 && discussion.filter({ !$0.isDeleted }).count == detail.commentCount
                      && discussion.last?.body == "продолжение-" + nonce + "-8" && store.selectedPost?.commentContinuation == nil,
                      "second discussion page and cache projection")
            guard let file = await store.mediaURL(media) else { throw Failure(label: "authenticated media file") }
            let bytes = try Data(contentsOf: file)
            try check(bytes == Data(contentsOf: harness.appendingPathComponent("expected.png")), "authenticated media bytes")
            await store.perform(.setSaved(postID: post, value: false))
            let deniedMedia = await store.mediaURL(media)
            try check(deniedMedia == nil && !FileManager.default.fileExists(atPath: file.path), "media 403 retained file")
            let forbidden = await store.loadPost(id: post)
            try check(forbidden == nil && store.post(id: post) == nil && store.selectedPost == nil, "detail 403 retained projection")
            let missing = await store.loadPost(id: second)
            try check(missing == nil && store.post(id: second) == nil && store.posts.isEmpty, "detail 404 retained projection")
            await store.refresh()
            try check(store.errorMessage != nil && store.posts.isEmpty && store.collections.isEmpty && store.preferences.interests.isEmpty, "refresh denial retained snapshot")
            evidence["title"] = detail.title; evidence["author"] = detail.author.name; evidence["comment"] = detail.comments[0].body
            evidence["aggregateComments"] = detail.commentCount; evidence["firstPageComments"] = detail.comments.count
            evidence["commentsAfterContinuation"] = discussion.count
            evidence["mediaBytes"] = bytes.count; evidence["postsAfterAccessLoss"] = store.posts.count
        default: throw Failure(label: "scenario")
        }
        await store.beginRevocationBarrier().value
        return String(decoding: try JSONSerialization.data(withJSONObject: evidence, options: [.sortedKeys]), as: UTF8.self)
    }
}
