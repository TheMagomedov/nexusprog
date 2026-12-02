import Foundation
import NexusCore
import NexusDomain
import NexusFeed
import NexusNetworking
import NexusPersistence

private struct FeedInteractionTarget {
    let post: String
    let comment: String?
    let kind: FeedCommandKind
    let reaction: FeedReactionKind?
    let saved: Bool?

    init(_ action: FeedAction) throws {
        switch action {
        case let .setLike(id, value):
            (post, comment, kind, reaction, saved) = (id, nil, .postReaction, value ? .heart : nil, nil)
        case let .setReaction(id, selected):
            (post, comment, kind, reaction, saved) = (id, nil, .postReaction, selected, nil)
        case let .setCommentReaction(id, commentID, selected):
            (post, comment, kind, reaction, saved) = (id, commentID, .commentReaction, selected, nil)
        case let .setSaved(id, enabled):
            (post, comment, kind, reaction, saved) = (id, nil, .bookmark, nil, enabled)
        default: throw FeedError.unavailable
        }
        guard UUID(uuidString: post)?.uuidString.lowercased() == post,
              comment.map({ UUID(uuidString: $0)?.uuidString.lowercased() == $0 }) ?? true
        else { throw FeedError.notFound }
    }

    private func wire(account: AccountID, operation: String) throws -> Data {
        var change: [String: Any] = ["kind": kind.rawValue]
        if let saved { change["enabled"] = saved }
        else { change["reaction"] = reaction?.rawValue as Any? ?? NSNull() }
        if let comment { change["comment"] = comment }
        return try JSONSerialization.data(withJSONObject: [
            "account": account.rawValue, "post": post, "operation": operation, "change": change
        ], options: [.sortedKeys])
    }

    func newIntent(account: AccountID) throws -> Data {
        try wire(account: account, operation: "feed:" + UUID().uuidString.lowercased())
    }

    func matches(_ row: FeedCommandRecord) throws -> Bool {
        // Previous app versions may have encoded the same immutable intent with different whitespace/order.
        let expected = try JSONSerialization.jsonObject(with: wire(account: row.accountID, operation: row.operationID))
        let stored = try JSONSerialization.jsonObject(with: row.intent)
        return (expected as? NSDictionary)?.isEqual(stored) == true
    }
}

struct InteractionDecision {
    enum Kind: String {
        case ready, post, lookup, refetch, rejected, settled
        case acceptedUnlocated = "accepted_unlocated", refetchComment = "refetch_comment"
        case commentAccessDenied = "comment_access_denied", commentNotFound = "comment_not_found"
        case settledComment = "settled_comment"
    }
    struct ClearGuard: Decodable { let account, post: String; let draft_id, draft_revision: UUID }
    let comment: String?
    let outcome: String?
    let clear: ClearGuard?
    let kind: Kind
    let matches: Bool?
    let body: Data?
    let state: String

    static func transition(_ intent: Data, previous: String?, _ activity: [String: Any]) throws -> Self {
        let activity = try JSONSerialization.data(withJSONObject: activity)
        let bytes = try FeedServerInteractionValidation.transition(intent: intent, previous: previous, activity: activity)
        guard let envelope = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              envelope["version"] as? Int == 1, envelope["ok"] as? Bool == true,
              let result = envelope["result"] as? [String: Any], let state = result["state"] as? String,
              let effect = result["effect"] as? [String: Any], let tag = effect["kind"] as? String,
              let kind = Kind(rawValue: tag) else { throw FeedError.unavailable }
        let body: Data?
        if kind == .post {
            guard let command = effect["body"] as? [String: Any] else { throw FeedError.unavailable }
            body = try JSONSerialization.data(withJSONObject: command, options: [.sortedKeys])
        } else { body = nil }
        let clear: ClearGuard?
        if let value = effect["clear_draft_if"] as? [String: Any] {
            clear = try JSONDecoder().decode(ClearGuard.self, from: JSONSerialization.data(withJSONObject: value))
        } else { clear = nil }
        return Self(comment: effect["comment"] as? String, outcome: effect["outcome"] as? String, clear: clear,
                    kind: kind, matches: effect["matches"] as? Bool, body: body, state: state)
    }
}

extension ServerFeedRepository {
    func perform(_ action: FeedAction) async throws -> FeedAccountSnapshot {
        guard let database = interactionDatabase else { throw FeedError.unavailable }
        if case let .submitComment(draft) = action {
            try await publishComment(draft, database: database)
            return try await preferenceSnapshot()
        }
        let target = try FeedInteractionTarget(action)
        try await requireCommandCapability()
        let owner = AccountID(accountID.rawValue.lowercased())
        let candidate = try await database.pendingFeedCommand(accountID: owner, postID: target.post, kind: target.kind,
                                                              commentID: target.comment)
        try requireActive()
        let row: FeedCommandRecord
        let preflighted: Bool
        if let candidate {
            row = candidate
            preflighted = false
        } else {
            try await validateInteractionTarget(post: target.post, comment: target.comment)
            let intent = try target.newIntent(account: owner)
            let initial = try InteractionDecision.transition(intent, previous: nil, ["kind": "stage"])
            guard initial.kind == .ready else { throw FeedError.corruptStorage }
            let staged = try await database.stageFeedCommand(accountID: owner, intent: intent, initialState: initial.state)
            switch staged {
            case let .inserted(new): row = new
            case let .existing(existing): row = existing
            }
            preflighted = true
        }
        try requireActive()
        let sameIntent = try target.matches(row)
        let confirmed = try await advanceInteraction(row, database: database, allowPost: sameIntent, preflighted: preflighted)
        guard confirmed, sameIntent else { throw FeedError.unavailable }
        return try await preferenceSnapshot()
    }

    /// A refresh visits one bounded page. Ready rows require another explicit action.
    func recoverPendingInteractions() async throws {
        guard let database = interactionDatabase, !recoveringInteractions else { return }
        recoveringInteractions = true
        defer { recoveringInteractions = false }
        let limit = 4
        let owner = AccountID(accountID.rawValue.lowercased())
        let rows = try await database.pendingFeedCommands(accountID: owner, afterOperationID: nextInteractionOperation, limit: limit)
        try requireActive()
        nextInteractionOperation = rows.count == limit ? rows.last?.operationID : nil
        try await recoverCommentPublications(database: database, owner: owner)
        try await recoverPostPublications()
        try await recoverForwards()
        for row in rows {
            do {
                _ = try await advanceInteraction(row, database: database, allowPost: false, preflighted: false)
            } catch is CancellationError { throw CancellationError() }
            catch FeedError.sessionChanged { throw FeedError.sessionChanged }
            catch {
                // A failed/ambiguous operation remains available on the next visit.
                try requireActive()
            }
        }
    }

    private func advanceInteraction(_ original: FeedCommandRecord, database: NexusDatabase,
                                    allowPost: Bool, preflighted: Bool) async throws -> Bool {
        var (row, decision) = try await dispatchCommand(original, database: database, allowPost: allowPost, preflighted: preflighted)
        var confirmedNow = false
        if decision.kind == .refetch {
            let canonical = try await canonicalBody(post: row.postID, comment: row.commentID)
            guard canonical.count <= 2 * 1024 * 1024, let body = String(data: canonical, encoding: .utf8) else {
                throw FeedError.unavailable
            }
            decision = try InteractionDecision.transition(row.intent, previous: row.state, ["kind": "confirm", "body": body])
            // The final CAS removes the refetch row directly. A crash can only leave work that rechecks live visibility.
            confirmedNow = decision.kind == .settled
            if !confirmedNow { row = try await persist(decision, from: row, in: database) }
        }
        switch decision.kind {
        case .settled, .rejected:
            try requireActive()
            guard try await database.removeFeedCommand(row) else { return false }
            try requireActive()
            return confirmedNow && decision.matches == true
        default: return false
        }
    }

    func dispatchCommand(_ original: FeedCommandRecord, database: NexusDatabase,
                         allowPost: Bool, preflighted: Bool) async throws -> (FeedCommandRecord, InteractionDecision) {
        try requireActive()
        var row = original
        var decision = try InteractionDecision.transition(row.intent, previous: row.state, ["kind": "inspect"])
        if decision.kind == .ready {
            guard allowPost else { return (row, decision) }
            if !preflighted { try await validateCommandTarget(row) }
            let attempt = UUID().uuidString.lowercased()
            let claim = try InteractionDecision.transition(row.intent, previous: row.state, [
                "kind": "claim", "attempt": attempt, "now_ms": Int64(floor(Date().timeIntervalSince1970 * 1000))
            ])
            guard claim.kind == .post, let body = claim.body,
                  let claimed = try await database.compareAndSwapFeedCommand(row, nextState: claim.state)
            else { return (row, decision) }
            row = claimed
            let response = try await interactionHTTP(.post, "/feed/commands", body: body)
            var reply: [String: Any] = [
                "kind": "reply", "attempt": attempt, "status": response.statusCode, "body": receiptBody(response)
            ]
            if response.statusCode == 429 { reply["retry_not_before_ms"] = retryDeadline(response) }
            decision = try InteractionDecision.transition(row.intent, previous: row.state, reply)
            do { row = try await persist(decision, from: row, in: database) }
            catch FeedError.unavailable {
                // A concurrent v2 lookup can acknowledge the operation before its original POST returns with the UUID.
                guard let draftID = row.draftID, let newer = try await database.pendingCommentPublication(
                    accountID: row.accountID, postID: row.postID, draftID: draftID),
                    newer.intent == row.intent,
                    try InteractionDecision.transition(newer.intent, previous: newer.state, ["kind": "inspect"]).kind == .acceptedUnlocated
                else { throw FeedError.unavailable }
                decision = try InteractionDecision.transition(newer.intent, previous: newer.state, reply)
                row = try await persist(decision, from: newer, in: database)
            }
            // Backoff and ambiguous replies stop here. Neither causes another POST during this call.
            if decision.kind == .ready || decision.kind == .lookup {
                if response.statusCode == 403 { throw FeedError.permissionDenied }
                throw FeedError.unavailable
            }
        } else if decision.kind == .lookup {
            let response = try await interactionHTTP(.get, "/operations/status",
                query: [URLQueryItem(name: "operation_id", value: row.operationID)])
            decision = try InteractionDecision.transition(row.intent, previous: row.state, [
                "kind": "lookup", "status": response.statusCode, "body": receiptBody(response)
            ])
            row = try await persist(decision, from: row, in: database)
        }
        try requireActive()
        return (row, decision)
    }

    private func validateCommandTarget(_ row: FeedCommandRecord) async throws {
        if row.kind == .publishComment {
            try await validatePublicationTarget(post: row.postID, reply: try publicationReply(row))
        } else {
            try await validateInteractionTarget(post: row.postID, comment: row.commentID)
        }
    }

    func persist(_ decision: InteractionDecision, from row: FeedCommandRecord,
                         in database: NexusDatabase) async throws -> FeedCommandRecord {
        try requireActive()
        if decision.state.utf8.elementsEqual(row.state.utf8) { return row }
        guard let next = try await database.compareAndSwapFeedCommand(row, nextState: decision.state) else {
            throw FeedError.unavailable
        }
        try requireActive()
        return next
    }

    func retryDeadline(_ response: HTTPResponse) -> Int64? {
        let now = Date()
        guard let delay = response.retryAfter(referenceDate: now) else { return nil }
        let components = delay.components
        let seconds = Double(components.seconds) + Double(components.attoseconds) / 1e18
        let deadline = ceil((now.timeIntervalSince1970 + seconds) * 1000)
        return deadline >= Double(Int64.max) ? Int64.max : Int64(deadline)
    }

    func receiptBody(_ response: HTTPResponse) -> String {
        guard response.body.count <= 16 * 1024 else { return "" }
        return String(data: response.body, encoding: .utf8) ?? ""
    }

    private func canonicalBody(post: String, comment: String?) async throws -> Data {
        let path = "/feed/posts/" + post + (comment.map { "/comments/" + $0 } ?? "")
        let response = try await interactionHTTP(.get, path)
        if response.statusCode == 403 { throw FeedError.permissionDenied }
        if response.statusCode == 404 || response.statusCode == 410 { throw FeedError.notFound }
        guard response.statusCode == 200 else { throw FeedError.unavailable }
        return response.body
    }

    func validateInteractionTarget(post: String, comment: String?, requiredAction: String? = nil) async throws {
        let body = try await canonicalBody(post: post, comment: comment)
        let read = comment.map { ["kind": "comment", "post_id": post, "id": $0] } ?? ["kind": "post", "id": post]
        let bytes = try FeedServerReadValidation.validate(account: accountID.rawValue,
            read: JSONSerialization.data(withJSONObject: read), response: body)
        struct Projection: Decodable {
            struct Viewer: Decodable { let allowed_actions: [String]? }
            let record_type: String?
            let viewer: Viewer?
        }
        let copy = try JSONDecoder().decode(FeedServerEnvelope<Projection>.self, from: bytes)
        guard copy.version == 1, copy.ok, let checked = copy.result else {
            if copy.error?.code == "feed_unavailable" { throw FeedError.permissionDenied }
            throw FeedError.unavailable
        }
        guard checked.body.record_type != "unavailable_comment" else { throw FeedError.notFound }
        if let requiredAction, let hints = checked.body.viewer?.allowed_actions, !hints.contains(requiredAction) {
            throw FeedError.permissionDenied
        }
    }

    func interactionHTTP(_ method: HTTPMethod, _ path: String, query: [URLQueryItem] = [],
                                 body: Data? = nil) async throws -> HTTPResponse {
        try requireActive()
        guard commandsEnabled else { throw FeedError.featureDisabled }
        let response: HTTPResponse
        do {
            response = try await client.send(APIRequest(method: method, path: path, query: query,
                headers: body == nil ? [:] : ["Content-Type": "application/json"], body: body,
                allowsAuthenticationRetry: method == .get, expectedAccountID: accountID, requiresCurrentCredentialOnResponse: true))
        } catch NexusError.unauthenticated { throw FeedError.sessionChanged }
        catch NexusError.cancelled { try Task.checkCancellation(); throw FeedError.sessionChanged }
        catch NexusError.forbidden { throw FeedError.permissionDenied }
        try requireActive()
        guard response.statusCode != 401 else { throw FeedError.sessionChanged }
        return response
    }
}
