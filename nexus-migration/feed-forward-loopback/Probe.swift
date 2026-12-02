import Foundation
import NexusCore
import NexusDomain
import NexusFeed
import NexusNetworking
import NexusPersistence
import NexusSecurity
@testable import NexusServerFeed

private struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

private func require(_ value: Bool, _ message: String) throws {
    guard value else { throw Failure(message) }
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
              !args[2].isEmpty else { throw Failure("fixture arguments") }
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
        let repo = ServerFeedRepository(context: FeedContext(accountID: owner, userID: owner, displayName: "Local Fixture"),
                                        client: AccountScopedHTTPClient(base: http, accountID: AccountID(owner)), database: db,
                                        localDraftOwner: .init(activeAccountID: { await vault.activeAccountID() }, isCurrent: { true }))
        let store = NexusFeedStore(repository: repo)
        await store.refresh()
        if !phase.hasPrefix("offline-") { try require(store.errorMessage == nil, "initial feed: \(store.errorMessage ?? "")") }
        let chat = "60000000-0000-4000-8000-000000000001"
        let group = "60000000-0000-4000-8000-000000000002"
        let postID = "20000000-0000-4000-8000-000000000001"
        let context = store.context
        let sentDraft = "Existing ordinary draft — " + chat
        var result: [String: Any] = ["phase": phase, "pid": ProcessInfo.processInfo.processIdentifier]
        if phase == "other-owner" {
            let entries = try await repo.forwardHistory(after: nil)
            try require(!store.snapshot.hasForwardHistory && entries.isEmpty,
                        "the active owner observed a foreign batch")
            try require(try await db.draft(accountID: AccountID(b), chatID: ChatID(chat)) == nil, "foreign chat draft")
        } else if phase.hasPrefix("offline-") {
            try require(store.errorMessage != nil && store.snapshot.hasForwardHistory, "offline history missing")
            guard let entry = try await repo.forwardHistory(after: nil).first else { throw Failure("rate-limited operation lost") }
            if phase == "offline-unknown" {
                try require(entry.deliveries.map(\.status) == [.awaitingReceipt], "already claimed send became ready offline")
                let preserved = try await repo.cancelUnsentForward(entry.id)
                try require(preserved.deliveries == entry.deliveries, "unknown delivery was cancelled")
            } else {
                try require(entry.deliveries.map(\.status) == [.ready], "unsent delivery was shown as posted after restart")
                let cancelled = try await repo.cancelUnsentForward(entry.id)
                try require(cancelled.isComplete && cancelled.deliveries.map(\.status) == [.cancelled], "offline cancel failed")
                try require(try await repo.forwardHistory(after: nil).first == cancelled, "cancelled delivery misreported in inbox")
                try await repo.finishForward(entry.id)
            }
        } else if phase.hasPrefix("resume-") {
            guard store.snapshot.hasForwardHistory, let entry = try await repo.forwardHistory(after: nil).first else {
                throw Failure("history entry unavailable after source removal")
            }
            if phase == "resume-missing" {
                try require(entry.deliveries.map(\.status) == [.acceptedUnlocated], "accepted unlocated receipt misreported in history")
            }
            let progress = try await repo.refreshForward(entry.id)
            guard progress.deliveries.count == 1, let row = progress.deliveries.first else { throw Failure("recipients changed") }
            if phase == "resume-missing" {
                try require(row.status == .acceptedUnlocated && !progress.isComplete, "missing receipt fabricated a message")
                let preserved = try await repo.cancelUnsentForward(entry.id)
                try require(preserved.deliveries == progress.deliveries, "cancel removed an uncertain send")
            } else {
                guard case let .created(id) = row.status else { throw Failure("exact message not verified: \(row.status)") }
                result["message"] = id
                try await repo.finishForward(entry.id)
                try require((try await repo.forwardHistory(after: nil)).isEmpty, "acknowledged history remains visible")
            }
        } else {
            guard let post = await store.loadPost(id: postID), let comment = post.comments.first else {
                throw Failure("could not load exact source or discussion")
            }
            let source = phase.contains("comment") ? FeedForwardPayload.comment(comment, in: post, context: context, locale: .current).source
                : FeedForwardPayload.post(post, context: context, locale: .current).source
            guard let share = store.forwardSession(for: source) else { throw Failure("share action unavailable") }
            await share.load()
            guard let review = share.review, share.error == nil else { throw Failure("source/targets: \(share.error ?? "missing")") }
            try require(Set(review.recipients.map(\.id)) == Set([chat, group]) && review.recipients.count == 2,
                        "unsafe recipient or missing writable recipient")
            try require(!review.author.isEmpty && !review.text.isEmpty, "missing source context")
            try await db.saveDraft(sentDraft, accountID: AccountID(a), chatID: ChatID(chat))
            share.select(chat)
            if phase == "known-post" || phase == "partial-cancel" { share.select(group) }
            share.commentary = "  Separate e\u{301} 🌙  "
            try require(share.batch == nil && !store.snapshot.hasForwardHistory, "selection sent a forward")
            if phase == "switch" {
                let pending = Task { await share.send() }
                let marker = path.appendingPathComponent("applied")
                let deadline = ContinuousClock.now.advanced(by: .seconds(12))
                while !FileManager.default.fileExists(atPath: marker.path), ContinuousClock.now < deadline {
                    try await Task.sleep(for: .milliseconds(20))
                }
                try require(FileManager.default.fileExists(atPath: marker.path), "socket post did not commit")
                await vault.setActiveAccountID(AccountID(b))
                try Data().write(to: path.appendingPathComponent("release-reply"))
                await pending.value
                try require(store.isRevoked && share.review == nil && share.batch == nil, "revoked owner received a late reply")
            } else { await share.send() }
            if phase == "interrupt-post" { throw Failure("held response returned to killed process") }
            if phase == "park-ready" {
                try require(share.batch?.deliveries.map(\.status) == [.ready], "throttled row was not retained")
            } else if phase == "switch" {
                try require(try await db.draft(accountID: AccountID(b), chatID: ChatID(chat)) == nil, "late receipt touched B's chat")
            } else if phase == "stale-comment" || phase == "destination-revoked" {
                try require(share.batch == nil && share.error != nil && share.review == nil, "changed review was accepted")
                if phase == "stale-comment" {
                    try require(store.post(id: postID)?.comments.isEmpty == true && store.forwardSession(for: source) == nil,
                                "denied comment remained available through the normal entry")
                } else {
                    try require(store.post(id: postID)?.comments.isEmpty == false, "recipient denial erased the source")
                }
            } else {
                guard let batch = share.batch, share.error == nil, store.snapshot.hasForwardHistory else {
                    throw Failure("send failed: \(share.error ?? "no result")")
                }
                let history = try await repo.forwardHistory(after: nil)
                try require(history.count == 1 && history.first == batch, "history disagrees with durable delivery: \(history)")
                if phase == "rejected" {
                    try require(batch.isComplete && batch.deliveries.map(\.status) == [.rejected], "authoritative rejection misreported")
                } else if phase == "partial-cancel" {
                    try require(!batch.isComplete && batch.deliveries.filter { $0.status == .ready }.count == 1,
                                "rate-limited row was lost")
                    await share.cancelUnsent()
                    try require(share.batch?.isComplete == true && share.batch?.deliveries.filter { $0.status == .cancelled }.count == 1,
                                "cancellation crossed into confirmed row")
                } else if phase == "wrong-window" {
                    try require(batch.deliveries.map(\.status) == [.awaitingMessage] && !batch.isComplete, "foreign window confirmed a message")
                    await share.check()
                    try require(share.batch?.isComplete == true, "corrected destination window was not confirmed")
                } else {
                    try require(batch.isComplete && batch.deliveries.allSatisfy {
                        if case .created = $0.status { return true }; return false
                    }, "unverified recipient: \(batch.deliveries)")
                }
                guard let finished = share.batch else { throw Failure("missing outcome") }
                result["confirmed"] = finished.deliveries.compactMap { row -> String? in
                    if case let .created(id) = row.status { return id }; return nil
                }
                try require(await share.acknowledge(), "completed batch did not release its source")
                try require(!store.snapshot.hasForwardHistory, "history was not cleared")
            }
        }
        if owner == a {
            try require(try await db.draft(accountID: AccountID(a), chatID: ChatID(chat)) == sentDraft, "destination draft changed")
        }
        return String(decoding: try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]), as: UTF8.self)
    }
}
