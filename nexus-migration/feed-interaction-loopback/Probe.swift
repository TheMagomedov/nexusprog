import Foundation
import NexusCore
import NexusDomain
import NexusFeed
import NexusNetworking
import NexusPersistence
import NexusSecurity
@testable import NexusAppFeature

private struct ProbeFailure: Error { let message: String }
private func check(_ fact: Bool, _ message: String) throws {
    guard fact else { throw ProbeFailure(message: message) }
}

@main struct FeedInteractionProbe {
    static let a = "10000000-0000-4000-8000-000000000001"
    static let b = "10000000-0000-4000-8000-000000000002"
    static let postID = "20000000-0000-4000-8000-000000000001"
    static let commentID = "30000000-0000-4000-8000-000000000001"

    static func main() async {
        do { print(try await run()) }
        catch {
            print("FAIL " + ((error as? ProbeFailure)?.message ?? "client runtime failed"))
            exit(1)
        }
    }

    @MainActor static func run() async throws -> String {
        let args = CommandLine.arguments
        let environment = ProcessInfo.processInfo.environment
        guard args.count == 4, let port = UInt16(args[1]), port != 0,
              let tokenA = environment["NEXUS_FEED_LOOPBACK_A"], let tokenB = environment["NEXUS_FEED_LOOPBACK_B"],
              !tokenA.isEmpty, !tokenB.isEmpty, tokenA != tokenB else { throw ProbeFailure(message: "fixture arguments") }
        let path = URL(fileURLWithPath: args[3], isDirectory: true)
        let origin = URL(string: "http://127.0.0.1:\(port)/api")!
        let env = try AppEnvironment(restBaseURL: origin, realtimeURL: origin, callSignalingURL: origin, isProduction: false)
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil; config.httpCookieStorage = nil; config.urlCredentialStorage = nil
        config.connectionProxyDictionary = [:]; config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForResource = 25
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let vault = InMemoryCredentialVault(tokens: [AccountID(a): TokenPair(accessToken: tokenA, refreshToken: UUID().uuidString),
            AccountID(b): TokenPair(accessToken: tokenB, refreshToken: UUID().uuidString)], activeAccountID: AccountID(a))
        let db = try NexusDatabase(path: path.appendingPathComponent("account.sqlite").path)
        let http = LiveAPIClient(environment: env, session: session, vault: vault)
        func store(_ owner: String) -> NexusFeedStore {
            let client = AccountScopedHTTPClient(base: http, accountID: AccountID(owner))
            let repository = ServerFeedRepository(context: FeedContext(accountID: owner, userID: owner, displayName: "Loopback"),
                                                  client: client, database: db)
            return NexusFeedStore(repository: repository)
        }
        let reader = store(a)
        let mode = args[2]
        let before = try await db.pendingFeedCommands(accountID: AccountID(a))
        try check(before.count == (["resume-accepted", "resume-unknown"].contains(mode) ? 1 : 0), "unexpected initial SQLite row count")
        let operation = before.first?.operationID
        await reader.refresh()
        func current() throws -> FeedPost {
            guard let post = reader.post(id: postID) else { throw ProbeFailure(message: "missing authorized timeline post") }
            return post
        }
        var result: [String: Any] = ["mode": mode, "pid": ProcessInfo.processInfo.processIdentifier]
        switch mode {
        case "publish-known", "interrupt-publication", "resume-publication":
            let body = "Черновик 👩🏽‍🚀 без дубля"
            _ = await reader.loadPost(id: postID)
            guard var draft = await reader.loadCommentDraft(postID: postID) else {
                throw ProbeFailure(message: "missing authorized composer")
            }
            if mode == "resume-publication" {
                try check(draft.body == body && draft.publicationStatus == .acceptedUnlocated, "unknown created ID cleared the draft")
                try check(!(await reader.submitComment(draft)), "ambiguous publication was submitted twice")
                let rows = try await db.pendingCommentPublications(accountID: AccountID(a))
                try check(rows.count == 1 && rows.first?.draftID == UUID(uuidString: draft.id), "recovered wrong publication")
                result["pendingPublication"] = rows.count
            } else {
                draft.body = body
                draft.replyToCommentID = commentID
                try check(await reader.saveCommentDraft(draft), "draft not saved")
                let published = await reader.submitComment(draft)
                try check(mode != "interrupt-publication" && published, "publication did not complete as expected")
                guard let detail = await reader.loadPost(id: postID), let after = await reader.loadCommentDraft(postID: postID) else {
                    throw ProbeFailure(message: "missing post or composer after publication")
                }
                try check(detail.comments.filter { $0.body == body && $0.id == "30000000-0000-4000-8000-000000000033" }.count == 1,
                          "canonical publication absent or duplicated")
                try check(after.body.isEmpty && after.id != draft.id, "published draft was not rotated")
                try check(try await db.pendingCommentPublications(accountID: AccountID(a)).isEmpty, "settled publication remained")
            }
        case "actions":
            let initial = try current()
            try check(initial.likeCount == 3 && !initial.isLiked && !initial.isSaved, "initial viewer and counts")
            try check(await reader.toggleLike(initial), "acknowledged heart tap")
            let liked = try current()
            try check(liked.isLiked && liked.likeCount == 4, "heart selection and canonical total")
            try check(await reader.toggleLike(liked), "acknowledged heart removal")
            let cleared = try current()
            try check(!cleared.isLiked && cleared.likeCount == 3, "cleared heart and canonical total")
            try check(await reader.toggleSave(cleared), "acknowledged bookmark")
            try check(try current().isSaved && reader.preferences.serverBookmarks == [postID], "canonical bookmark and preferences")
            let detail = await reader.loadPost(id: postID)
            try check(detail?.comments.first?.id == commentID, "canonical comment loaded")
            try check(await reader.setCommentReaction(postID: postID, commentID: commentID, reaction: .fire), "acknowledged comment reaction")
            let item = try current().comments.first
            let count = item?.reactions.first { $0.kind == .fire }?.count
            try check(item?.selectedReaction == .fire && count == 3, "canonical comment reaction total")
            result["heartTotals"] = [initial.likeCount, liked.likeCount, cleared.likeCount]
            result["commentFire"] = count
        case "interrupt-comment", "interrupt-bookmark":
            if mode == "interrupt-comment" {
                _ = await reader.loadPost(id: postID)
                _ = await reader.setCommentReaction(postID: postID, commentID: commentID, reaction: .fire)
            } else { _ = await reader.toggleSave(try current()) }
            throw ProbeFailure(message: "the writing process returned before the simulated crash")
        case "resume-accepted":
            guard let detail = await reader.loadPost(id: postID), let item = detail.comments.first else { throw ProbeFailure(message: "recovered detail") }
            try check(detail.commentCount == 1 && item.id == commentID && item.selectedReaction == .fire
                      && item.reactions.first(where: { $0.kind == .fire })?.count == 3, "recovered canonical comment")
            result["recoveredOperation"] = operation
            result["commentFire"] = 3
        case "resume-unknown":
            let visible = try current()
            try check(visible.isSaved, "live viewer state after server applied the uncertain command")
            try check(!(await reader.toggleSave(visible)), "a missing receipt authorized a new command")
            await reader.refresh()
            let uncertain = try await db.pendingFeedCommands(accountID: AccountID(a))
            try check(uncertain.count == 1 && uncertain.first?.operationID == operation, "uncertain row identity changed")
            result["retainedOperation"] = operation
        case "switch":
            let initial = try current()
            let pending = Task { await reader.toggleSave(initial) }
            let deadline = ContinuousClock.now.advanced(by: .seconds(15))
            while !FileManager.default.fileExists(atPath: path.appendingPathComponent("applied").path) {
                guard ContinuousClock.now < deadline else { throw ProbeFailure(message: "local POST did not arrive") }
                try await Task.sleep(for: .milliseconds(10))
            }
            await vault.setActiveAccountID(AccountID(b))
            let second = store(b)
            await second.refresh()
            try check(second.posts.count == 1 && second.posts.first?.id == postID && second.posts.first?.title == "B"
                      && second.posts.first?.isSaved == false, "second account projection")
            try Data().write(to: path.appendingPathComponent("release-reply"))
            try check(!(await pending.value), "late first credential acknowledged the old tap")
            try check(second.posts.first?.isSaved == false && second.preferences.serverBookmarks == [], "late response contaminated B")
            try check(try await db.pendingFeedCommands(accountID: AccountID(b)).isEmpty, "A's mutation appeared in B's outbox")
            result["secondTitle"] = second.posts.first?.title
            result["secondSaved"] = second.posts.first?.isSaved
            await second.beginRevocationBarrier().value
        default: throw ProbeFailure(message: "unknown scenario")
        }
        let pendingRows = try await db.pendingFeedCommands(accountID: AccountID(a))
        try check(pendingRows.count == (mode == "resume-unknown" || mode == "switch" ? 1 : 0), "final durable slot count")
        result["pending"] = pendingRows.count
        await reader.beginRevocationBarrier().value
        return String(decoding: try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]), as: UTF8.self)
    }
}
