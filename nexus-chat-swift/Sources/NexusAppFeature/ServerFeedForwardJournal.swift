import Foundation
import NexusCore
import NexusDomain
import NexusFeed

/// Allocate the two independent identities once per recipient when the user confirms a share.
struct ServerFeedForwardTarget: Sendable {
    let chat: String
    let client = UUID().uuidString.lowercased()
    let operation = "feed:" + UUID().uuidString.lowercased()
}

struct ServerFeedForwardRow: Decodable, Sendable {
    struct Intent: Decodable, Sendable {
        struct Change: Decodable, Sendable {
            struct Source: Decodable, Sendable {
                let kind: String
                let expected_revision: String
                let comment_id: String?
            }
            let source: Source
            let commentary: String?
        }
        let account, post: String
        let change: Change
    }
    struct Outcome: Decodable, Sendable {
        let kind: String
        let message: String?
    }
    let operation, chat, client: String
    let intent: Intent?
    let state: String?
    let phase: String?
    let outcome: Outcome?
}

struct ServerFeedForwardBatch: Decodable, Sendable {
    let rows: [ServerFeedForwardRow]
    let acknowledged: Bool
}

struct ServerFeedPendingForward: Decodable, Sendable {
    let batch: UUID
    let row: ServerFeedForwardRow
}

struct ServerFeedForwardInboxBatch: Decodable, Sendable, Identifiable {
    let id: UUID
    let rows: [ServerFeedForwardRow]
    private enum CodingKeys: String, CodingKey { case id = "batch_id", rows }
}

struct ServerFeedPendingBatch: Sendable {
    let batch: UUID
    let record: ServerFeedForwardBatch
}

struct ServerFeedForwardDecision: Sendable {
    let row: ServerFeedForwardRow
    let kind: String
    let body: Data?
    let chat, message: String?
}

extension ServerFeedRepository {
    private func forwardJournal(_ action: [String: Any]) async throws -> Data {
        try await requireLocalJournalOwner()
        guard let database = interactionDatabase else { throw FeedError.featureDisabled }
        let command = try JSONSerialization.data(withJSONObject: action, options: [.sortedKeys])
        let data: Data
        do {
            data = try await database.performServerForwardJournal(accountID: AccountID(accountID.rawValue.lowercased()),
                                                                  command: command)
        } catch NexusError.cancelled {
            try Task.checkCancellation()
            throw FeedError.sessionChanged
        }
        try await requireLocalJournalOwner()
        return data
    }

    private func forwardID(_ raw: String) throws -> String {
        guard let id = UUID(uuidString: raw) else { throw FeedError.unavailable }
        return id.uuidString.lowercased()
    }

    func stageForward(batch: UUID, post: String, comment: String?, revision: String,
                      targets: [ServerFeedForwardTarget], commentary: String?) async throws -> ServerFeedForwardBatch {
        guard (1...200).contains(targets.count), (commentary?.utf8.count ?? 0) <= 16_000,
              (commentary?.unicodeScalars.count ?? 0) <= 4_000 else { throw FeedError.unavailable }
        let post = try forwardID(post), owner = accountID.rawValue.lowercased()
        var source = ["kind": "feed_post", "expected_revision": revision]
        if let comment {
            source["kind"] = "feed_comment"
            source["comment_id"] = try forwardID(comment)
        }
        let intents: [[String: Any]] = try targets.map { target in
            let change: [String: Any] = ["kind": "forward", "chat": try forwardID(target.chat), "client": target.client,
                                         "source": source, "commentary": commentary as Any? ?? NSNull()]
            return ["account": owner, "post": post, "operation": target.operation, "change": change]
        }
        let data = try await forwardJournal(["op": "stage", "batch": batch.uuidString.lowercased(), "intents": intents])
        return try JSONDecoder().decode(ServerFeedForwardBatch.self, from: data)
    }

    func forwardBatch(_ batch: UUID) async throws -> ServerFeedForwardBatch? {
        struct Reply: Decodable { let batch: ServerFeedForwardBatch? }
        let data = try await forwardJournal(["op": "batch", "batch": batch.uuidString.lowercased()])
        return try JSONDecoder().decode(Reply.self, from: data).batch
    }

    func currentForward(post: String, comment: String?) async throws -> ServerFeedPendingBatch? {
        struct Reply: Decodable { let batch_id: UUID?; let batch: ServerFeedForwardBatch? }
        let data = try await forwardJournal(["op": "source", "post": try forwardID(post),
                                             "comment": try comment.map(forwardID) as Any? ?? NSNull()])
        let result = try JSONDecoder().decode(Reply.self, from: data)
        switch (result.batch_id, result.batch) {
        case (nil, nil): return nil
        case let (id?, record?) where !record.acknowledged: return ServerFeedPendingBatch(batch: id, record: record)
        default: throw FeedError.corruptStorage
        }
    }

    func pendingForwards(after: String?, limit: Int) async throws -> [ServerFeedPendingForward] {
        struct Reply: Decodable { let rows: [ServerFeedPendingForward] }
        let data = try await forwardJournal(["op": "pending", "after": after as Any? ?? NSNull(), "limit": limit])
        return try JSONDecoder().decode(Reply.self, from: data).rows
    }

    func forwardInbox(after: UUID?, limit: Int) async throws -> [ServerFeedForwardInboxBatch] {
        struct Reply: Decodable { let batches: [ServerFeedForwardInboxBatch] }
        let data = try await forwardJournal(["op": "inbox", "after": after?.uuidString.lowercased() as Any? ?? NSNull(),
                                             "limit": limit])
        return try JSONDecoder().decode(Reply.self, from: data).batches
    }

    /// The Rust transaction persists the new state before releasing a single HTTP POST body.
    func advanceForward(batch: UUID, row: ServerFeedForwardRow,
                        activity: [String: Any]) async throws -> ServerFeedForwardDecision {
        struct Reply: Decodable {
            struct Effect: Decodable { let kind: String; let chat, message: String? }
            let row: ServerFeedForwardRow
            let effect: Effect
        }
        try Task.checkCancellation()
        guard let state = row.state, row.outcome == nil,
              row.intent?.account == accountID.rawValue.lowercased() else { throw FeedError.sessionChanged }
        let data = try await forwardJournal(["op": "advance", "batch": batch.uuidString.lowercased(),
                                             "operation": row.operation, "expected_state": state, "activity": activity])
        let reply = try JSONDecoder().decode(Reply.self, from: data)
        guard reply.row.operation == row.operation, reply.row.client == row.client, reply.row.chat == row.chat
        else { throw FeedError.corruptStorage }
        let body: Data?
        if reply.effect.kind == "post_forward" {
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let effect = object["effect"] as? [String: Any], let command = effect["body"] as? [String: Any],
                  command["operation_id"] as? String == row.operation, command["client_message_id"] as? String == row.client,
                  command["target_chat_id"] as? String == row.chat else { throw FeedError.corruptStorage }
            body = try JSONSerialization.data(withJSONObject: command, options: [.sortedKeys])
        } else {
            body = nil
        }
        return ServerFeedForwardDecision(row: reply.row, kind: reply.effect.kind, body: body,
                                         chat: reply.effect.chat, message: reply.effect.message)
    }

    func cancelReadyForwards(_ batch: UUID) async throws -> ServerFeedForwardBatch {
        struct Reply: Decodable { let batch: ServerFeedForwardBatch }
        let data = try await forwardJournal(["op": "cancel_ready", "batch": batch.uuidString.lowercased()])
        return try JSONDecoder().decode(Reply.self, from: data).batch
    }

    func acknowledgeForward(_ batch: UUID) async throws -> ServerFeedForwardBatch {
        let data = try await forwardJournal(["op": "acknowledge", "batch": batch.uuidString.lowercased()])
        return try JSONDecoder().decode(ServerFeedForwardBatch.self, from: data)
    }
}
