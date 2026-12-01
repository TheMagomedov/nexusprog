import Foundation
import NexusCore
import NexusDomain
import NexusFeed
import NexusNetworking
import NexusPersistence
import NexusSecurity
@testable import NexusAppFeature

private struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

private func require(_ value: Bool, _ message: String) throws {
    guard value else { throw Failure(message) }
}

// The production coordinator binds ServerPostDraftOwner to its current signed-in
// profile and store generation. This host owns only its ephemeral fixture session.
@MainActor private final class AccountPresentation {
    let owner: AccountID
    var generation = UUID()
    init(_ owner: AccountID) { self.owner = owner }
}

@main private struct Probe {
    static let a = "10000000-0000-4000-8000-000000000001"
    static let b = "10000000-0000-4000-8000-000000000002"

    static func main() async {
        do {
            print(try await run())
        } catch {
            print("Probe failed: \(error)")
            exit(1)
        }
    }

    @MainActor static func run() async throws -> String {
        let args = CommandLine.arguments
        let environment = ProcessInfo.processInfo.environment
        guard args.count == 4, let port = UInt16(args[1]), port != 0,
              let tokenA = environment["NEXUS_FEED_LOOPBACK_A"], !tokenA.isEmpty,
              let tokenB = environment["NEXUS_FEED_LOOPBACK_B"], !tokenB.isEmpty, tokenA != tokenB,
              let nonce = environment["NEXUS_POST_VECTOR"], !nonce.isEmpty else { throw Failure("fixture arguments") }
        let phase = args[2]
        let owner = phase == "other-owner" ? b : a
        let path = URL(fileURLWithPath: args[3], isDirectory: true)
        let origin = URL(string: "http://127.0.0.1:\(port)/api")!
        let env = try AppEnvironment(restBaseURL: origin, realtimeURL: origin, callSignalingURL: origin, isProduction: false)
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.connectionProxyDictionary = [:]
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForResource = 30
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let vault = InMemoryCredentialVault(tokens: [
            AccountID(a): TokenPair(accessToken: tokenA, refreshToken: UUID().uuidString),
            AccountID(b): TokenPair(accessToken: tokenB, refreshToken: UUID().uuidString)
        ], activeAccountID: AccountID(owner))
        let db = try NexusDatabase(path: path.appendingPathComponent("account.sqlite").path)
        let http = LiveAPIClient(environment: env, session: session, vault: vault)
        let account = AccountID(owner)
        let presentation = AccountPresentation(account)
        let generation = presentation.generation
        let draftOwner = ServerPostDraftOwner(activeAccountID: { await vault.activeAccountID() }) {
            presentation.owner == account && presentation.generation == generation
        }
        let repo = ServerFeedRepository(context: FeedContext(accountID: owner, userID: owner, displayName: "Local Fixture"),
                                        client: AccountScopedHTTPClient(base: http, accountID: account), database: db, localDraftOwner: draftOwner)
        let store = NexusFeedStore(repository: repo)
        await store.refresh()
        let offline = phase.hasPrefix("offline-")
        try require((store.errorMessage != nil) == offline, "initial feed: \(store.errorMessage ?? "")")
        try require(await store.preparePostComposer(), "open composer: \(store.errorMessage ?? "")")
        let initial = store.draft.id
        var result: [String: Any] = ["phase": phase, "pid": ProcessInfo.processInfo.processIdentifier,
                                     "owner": owner, "openedDraft": initial]
        let question = phase == "known-question"
        let title = question ? "Один вопрос \(nonce)?" : "  e\u{301} \(nonce)  "
        let body = question ? "" : "Мой текст 👩🏽‍🚀\n\(nonce)  "
        let tags = ["слово", "e\u{301}"]
        let forkBody = "Следующий черновик \(nonce)"
        switch phase {
        case "known-text", "known-question", "interrupt-post":
            try require(store.draft.isEmpty && store.draft.publicationStatus == nil, "fresh draft required")
            store.draft.kind = question ? .question : .text
            store.draft.category = question ? .questions : .design
            store.draft.title = title
            store.draft.body = body
            store.draft.tags = tags
            try require(await store.saveDraft(store.draft), "save: \(store.errorMessage ?? "")")
            let published = await store.publishDraft()
            guard phase != "interrupt-post" else { throw Failure("held HTTP reply unexpectedly returned") }
            try require(published && store.noticeMessage == "Опубликовано.", "publish: \(store.errorMessage ?? "")")
            guard let post = store.posts.first(where: { $0.title.utf8.elementsEqual(title.utf8) }) else {
                throw Failure("missing canonical timeline post")
            }
            try require(post.id != initial && post.author.id == owner && post.community == nil &&
                        post.kind == (question ? .question : .text) && post.category == (question ? .questions : .design) &&
                        post.body.utf8.elementsEqual(body.utf8) &&
                        post.tags.elementsEqual(tags, by: { $0.utf8.elementsEqual($1.utf8) }) &&
                        post.likeCount == 7, "owner, counters or exact content was lost")
            result["serverID"] = post.id
            result["likes"] = post.likeCount
            try require(await store.preparePostComposer(), "reopen settled composer")
            try require(store.draft.id != initial && store.draft.isEmpty && store.draft.publicationStatus == nil, "settled draft remained")
            result["freshDraft"] = store.draft.id
        case "resume-lost", "fork":
            let visible = store.posts.filter { $0.body.utf8.elementsEqual(body.utf8) }
            try require(visible.count == 2 && Set(visible.map(\.id)).count == 2, "expected two indistinguishable post bodies")
            try require(store.draft.body.utf8.elementsEqual(body.utf8) &&
                        store.draft.title.utf8.elementsEqual(title.utf8) &&
                        store.draft.publicationStatus == .acceptedUnlocated, "lost publication not reconciled against original draft")
            result["visibleMatchingIDs"] = visible.map(\.id)
            if phase == "resume-lost" {
                let sent = await store.publishDraft()
                try require(!sent && store.draft.id == initial && store.draft.publicationStatus == .acceptedUnlocated,
                            "unlocated receipt was resubmitted or lost")
                result["refusedSecondSubmission"] = true
            } else {
                store.draft.body = forkBody
                try require(await store.saveDraft(store.draft), "pending draft fork: \(store.errorMessage ?? "")")
                try require(await store.preparePostComposer(), "reopen fork")
                try require(store.draft.body == forkBody && store.draft.id != initial &&
                            store.draft.publicationStatus == nil, "new draft aliases immutable publication")
                result["forkID"] = store.draft.id
            }
        case "reopen-fork":
            try require(store.draft.body == forkBody && store.draft.publicationStatus == nil, "fork did not survive process restart")
        case "offline-save", "offline-reopen":
            let longTitle = String(repeating: "T", count: 141)
            let longBody = String(repeating: "👩🏽‍🚀", count: 8001) + nonce
            if phase == "offline-save" {
                try require(store.draft.isEmpty, "unexpected initial offline draft")
                store.draft.body = "Local note " + nonce
                try require(await store.saveDraft(store.draft), "valid offline save")
                try require(!(await store.publishDraft()), "offline capability published a valid note")
                store.draft.title = longTitle
                store.draft.body = longBody
                try require(await store.saveDraft(store.draft), "local save after capability outage")
            }
            try require(store.draft.title == longTitle && store.draft.body.utf8.elementsEqual(longBody.utf8),
                        "offline draft text was truncated")
            try require(!(await store.publishDraft()), "offline over-limit draft was submitted")
            if phase == "offline-reopen" {
                store.draft.body = "stale account"
                await vault.setActiveAccountID(AccountID(b))
                try require(!(await store.saveDraft(store.draft)), "inactive credential owner wrote to A")
                await vault.setActiveAccountID(account)
                presentation.generation = UUID()
                try require(!(await store.saveDraft(store.draft)), "outdated coordinator generation wrote to A")
                result["refusedStaleOwner"] = true
            }
            result["savedBodyBytes"] = longBody.utf8.count
        case "other-owner":
            try require(store.posts.isEmpty && store.draft.isEmpty && store.draft.publicationStatus == nil, "account A leaked into B")
            store.draft.body = "Другой аккаунт \(nonce)"
            try require(await store.saveDraft(store.draft), "save isolated B draft")
        default:
            throw Failure("unknown phase")
        }
        let encoded = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
        return String(decoding: encoded, as: UTF8.self)
    }
}
