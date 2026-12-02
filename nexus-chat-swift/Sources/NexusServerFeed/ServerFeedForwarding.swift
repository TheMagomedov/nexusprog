import Foundation
import NexusChatList
import NexusCore
import NexusDomain
import NexusFeed
import NexusMessaging
import NexusNetworking

extension ServerFeedRepository: FeedServerForwarding {
    private func checkedForwardSource(_ source: FeedForwardPayload.Source) throws -> String {
        try requireActive()
        guard source.belongs(to: context.accountID), UUID(uuidString: source.postID)?.uuidString.lowercased() == source.postID,
              source.commentID.map({ UUID(uuidString: $0)?.uuidString.lowercased() == $0 }) ?? true,
              let revision = source.expectedRevision, !revision.isEmpty else { throw FeedError.staleCursor }
        return revision
    }

    private func forwardRead(_ path: String) async throws -> Data {
        let response = try await interactionHTTP(.get, path)
        switch response.statusCode {
        case 200 where response.body.count <= 8 * 1024 * 1024: return response.body
        case 403: throw FeedError.permissionDenied
        case 404, 410: throw FeedError.notFound
        default: throw FeedError.unavailable
        }
    }

    private func forwardPreview(_ source: FeedForwardPayload.Source) async throws -> FeedForwardPayload {
        let revision = try checkedForwardSource(source)
        let path = "/feed/posts/" + source.postID
        let post: FeedPost
        do { post = try publishedProjection(try await forwardRead(path), id: source.postID) }
        catch let reason as FeedError where [.notFound, .permissionDenied].contains(reason) {
            throw FeedForwardSourceFailure.post(reason)
        }
        guard let id = source.commentID else {
            guard post.serverPostRevision == revision else { throw FeedForwardSourceFailure.post(.staleCursor) }
            return .post(post, context: context, locale: .current)
        }
        let bytes: Data
        do { bytes = try await forwardRead(path + "/comments/" + id) }
        catch let reason as FeedError where [.notFound, .permissionDenied].contains(reason) {
            throw FeedForwardSourceFailure.comment(reason)
        }
        let checked = try FeedServerReadValidation.validate(account: accountID.rawValue, read:
            JSONSerialization.data(withJSONObject: ["kind": "comment", "id": id, "post_id": source.postID]), response: bytes)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let envelope = try decoder.decode(FeedServerEnvelope<ServerFeedComments.Row>.self, from: checked)
        guard envelope.version == 1, envelope.ok,
              let comment = try envelope.result?.body.presentation(), !comment.isDeleted else {
            if envelope.error?.code == "feed_invalid" { throw FeedError.unavailable }
            throw FeedForwardSourceFailure.comment(.permissionDenied)
        }
        guard comment.serverRevision == revision else { throw FeedForwardSourceFailure.comment(.staleCursor) }
        return .comment(comment, in: post, context: context, locale: .current)
    }

    private func forwardRecipients() async throws -> [FeedForwardRecipient] {
        let data = try await forwardRead("/chats/")
        return try ChatListWireDecoder().decodeForwardCandidates(data, accountID: accountID).compactMap { chat in
            guard let uuid = UUID(uuidString: chat.chatID.rawValue), chat.accountID == accountID,
                  let kind = FeedForwardRecipient.Kind(rawValue: chat.kind.rawValue),
                  MessagingForwardTarget(accountID: accountID, chatID: chat.chatID, title: chat.title,
                                         kind: chat.kind, role: chat.role).isWritable,
                  !chat.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return FeedForwardRecipient(id: uuid.uuidString.lowercased(), title: chat.title, kind: kind)
        }
    }

    func reviewForward(_ source: FeedForwardPayload.Source) async throws -> FeedForwardReview {
        try await requireCommandCapability()
        let preview = try await forwardPreview(source)
        let recipients = try await forwardRecipients()
        try requireActive()
        return .init(author: preview.author.name, title: preview.title, text: preview.text,
                     attachmentCount: preview.attachments.count + (preview.sticker == nil ? 0 : 1), recipients: recipients)
    }

    private func validateForwardRecipients(_ chosen: [FeedForwardRecipient], source: FeedForwardPayload.Source) async throws {
        guard (1...200).contains(chosen.count), Set(chosen.map(\.id)).count == chosen.count else { throw FeedError.unavailable }
        _ = try await forwardPreview(source)
        let current = Dictionary(uniqueKeysWithValues: try await forwardRecipients().map { ($0.id, $0) })
        guard chosen.allSatisfy({ current[$0.id] == $0 }) else { throw FeedError.permissionDenied }
    }

    func existingForward(_ source: FeedForwardPayload.Source) async throws -> FeedForwardBatch? {
        _ = try checkedForwardSource(source)
        guard let found = try await currentForward(post: source.postID, comment: source.commentID) else { return nil }
        return try await projectForward(found.record, id: found.batch)
    }

    private func repeatOf(_ prior: ServerFeedPendingBatch, source: FeedForwardPayload.Source,
                          recipients: [FeedForwardRecipient], commentary: String?) async throws -> FeedForwardBatch {
        guard Set(prior.record.rows.map(\.chat)) == Set(recipients.map(\.id)), let intent = prior.record.rows.first?.intent,
              intent.change.source.expected_revision == source.expectedRevision,
              intent.change.commentary.map({ Data($0.utf8) }) == commentary.map({ Data($0.utf8) }) else {
            throw FeedError.invalidInput("У этого источника уже есть пересылка. Проверьте прежних получателей.")
        }
        return try await projectForward(prior.record, id: prior.batch)
    }

    func sendForward(_ source: FeedForwardPayload.Source, to recipients: [FeedForwardRecipient],
                     commentary: String?, batch: UUID) async throws -> FeedForwardBatch {
        try await requireCommandCapability()
        let revision = try checkedForwardSource(source)
        guard (1...200).contains(recipients.count), Set(recipients.map(\.id)).count == recipients.count else { throw FeedError.unavailable }
        guard commentary.map({ $0.unicodeScalars.count <= 4000 && $0.utf8.count <= 16_000 }) ?? true else {
            throw FeedError.invalidInput("Комментарий к пересылке — до 4000 символов.")
        }
        if let prior = try await currentForward(post: source.postID, comment: source.commentID) {
            return try await repeatOf(prior, source: source, recipients: recipients, commentary: commentary)
        }
        try await validateForwardRecipients(recipients, source: source)
        let staged: ServerFeedForwardBatch
        do {
            staged = try await stageForward(batch: batch, post: source.postID, comment: source.commentID, revision: revision,
                targets: recipients.map { ServerFeedForwardTarget(chat: $0.id) }, commentary: commentary)
        } catch NexusError.conflict(code: "stale_feed_forward") {
            guard let prior = try await currentForward(post: source.postID, comment: source.commentID) else { throw FeedError.staleCursor }
            return try await repeatOf(prior, source: source, recipients: recipients, commentary: commentary)
        }
        return try await driveForward(staged, id: batch, recipients: recipients, source: source)
    }

    func retryForward(_ batch: UUID, source: FeedForwardPayload.Source, to recipients: [FeedForwardRecipient]) async throws -> FeedForwardBatch {
        try await requireCommandCapability()
        let revision = try checkedForwardSource(source)
        guard let record = try await forwardBatch(batch), !record.acknowledged, let intent = record.rows.first?.intent,
              intent.post == source.postID, intent.change.source.comment_id == source.commentID,
              intent.change.source.expected_revision == revision else { throw FeedError.staleCursor }
        try await validateForwardRecipients(recipients, source: source)
        let selected = Set(recipients.map(\.id))
        guard selected.isSubset(of: Set(record.rows.map(\.chat))) else { throw FeedError.permissionDenied }
        return try await driveForward(record, id: batch, recipients: recipients, source: source)
    }

    func refreshForward(_ batch: UUID) async throws -> FeedForwardBatch {
        try await requireCommandCapability()
        guard let record = try await forwardBatch(batch), !record.acknowledged else { throw FeedError.notFound }
        return try await driveForward(record, id: batch, recipients: [], source: nil)
    }

    func recoverForwards() async throws {
        let rows = try await pendingForwards(after: nextForwardOperation, limit: 4)
        nextForwardOperation = rows.count == 4 ? rows.last?.row.operation : nil
        for pending in rows {
            do { _ = try await dispatchForward(pending.row, batch: pending.batch, mayClaim: false) }
            catch is CancellationError { throw CancellationError() }
            catch FeedError.sessionChanged { throw FeedError.sessionChanged }
            catch { try requireActive() }
        }
    }

    func forwardHistory(after: UUID?) async throws -> [FeedForwardBatch] {
        try await forwardInbox(after: after, limit: 20).map { batch in
            FeedForwardBatch(id: batch.id, deliveries: try batch.rows.map { row in
                .init(chat: row.chat, status: try deliveryStatus(phase: row.phase, row: row))
            })
        }
    }

    func cancelUnsentForward(_ batch: UUID) async throws -> FeedForwardBatch {
        try await projectForward(cancelReadyForwards(batch), id: batch)
    }

    func finishForward(_ batch: UUID) async throws { _ = try await acknowledgeForward(batch) }

    private func driveForward(_ record: ServerFeedForwardBatch, id: UUID, recipients: [FeedForwardRecipient],
                              source: FeedForwardPayload.Source?) async throws -> FeedForwardBatch {
        let eligible = Dictionary(uniqueKeysWithValues: recipients.map { ($0.id, $0) })
        var usedPreflight = false
        var observed = [String: FeedForwardDelivery.Status]()
        for row in record.rows where row.outcome == nil {
            do {
                if let chosen = eligible[row.chat], let source {
                    if usedPreflight {
                        do { try await validateForwardRecipients([chosen], source: source) }
                        catch let failure as FeedError where [.permissionDenied, .notFound, .staleCursor].contains(failure) {
                            observed[row.chat] = .sourceOrRecipientChanged
                            continue
                        }
                    }
                    usedPreflight = true
                }
                let decision = try await dispatchForward(row, batch: id, mayClaim: eligible[row.chat] != nil)
                if decision.kind == "forward_access_denied" { observed[row.chat] = .messageAccessDenied }
                if decision.kind == "forward_not_found" { observed[row.chat] = .messageNotFound }
            }
            catch is CancellationError { throw CancellationError() }
            catch let source as FeedForwardSourceFailure { throw source }
            catch FeedError.sessionChanged { throw FeedError.sessionChanged }
            catch { try requireActive() }
        }
        guard let current = try await forwardBatch(id), !current.acknowledged else { throw FeedError.staleCursor }
        return try await projectForward(current, id: id, observed: observed)
    }

    private func dispatchForward(_ initial: ServerFeedForwardRow, batch: UUID, mayClaim: Bool) async throws -> ServerFeedForwardDecision {
        var current = try await advanceForward(batch: batch, row: initial, activity: ["kind": "inspect"])
        if current.kind == "ready" && mayClaim {
            let attempt = UUID().uuidString.lowercased()
            current = try await advanceForward(batch: batch, row: current.row, activity: ["kind": "claim", "attempt": attempt,
                                                    "now_ms": Int64(floor(Date().timeIntervalSince1970 * 1000))])
            guard current.kind == "post_forward", let body = current.body else { return current }
            let response = try await interactionHTTP(.post, "/feed/forward", body: body)
            var activity: [String: Any] = ["kind": "reply", "attempt": attempt, "status": response.statusCode, "body": receiptBody(response)]
            if response.statusCode == 429 { activity["retry_not_before_ms"] = retryDeadline(response) }
            do { current = try await advanceForward(batch: batch, row: current.row, activity: activity) }
            catch NexusError.conflict(code: "stale_feed_forward") {
                guard let newer = try await forwardBatch(batch)?.rows.first(where: { $0.operation == initial.operation && $0.client == initial.client }),
                      newer.outcome == nil,
                      try await advanceForward(batch: batch, row: newer, activity: ["kind": "inspect"]).kind == "accepted_unlocated"
                else { throw FeedError.staleCursor }
                current = try await advanceForward(batch: batch, row: newer, activity: activity)
            }
        } else if current.kind == "lookup" || current.kind == "accepted_unlocated" {
            let response = try await interactionHTTP(.get, "/operations/status", query: [.init(name: "operation_id", value: initial.operation)])
            current = try await advanceForward(batch: batch, row: current.row, activity: ["kind": "lookup", "status": response.statusCode,
                                                                                          "body": receiptBody(response)])
        }
        if current.kind == "refetch_forward" {
            guard let message = current.message, current.chat == initial.chat, UUID(uuidString: message)?.uuidString.lowercased() == message else {
                throw FeedError.corruptStorage
            }
            let response = try await interactionHTTP(.get, "/messages/window/" + message,
                query: [.init(name: "before_limit", value: "0"), .init(name: "after_limit", value: "0")])
            guard response.body.count <= 2 * 1024 * 1024 else { throw FeedError.unavailable }
            current = try await advanceForward(batch: batch, row: current.row, activity: ["kind": "confirm_forward",
                "chat": initial.chat, "message": message, "status": response.statusCode, "body": String(data: response.body, encoding: .utf8) ?? ""])
        }
        return current
    }

    private func terminalStatus(_ row: ServerFeedForwardRow) throws -> FeedForwardDelivery.Status? {
        guard let outcome = row.outcome else { return nil }
        if outcome.kind == "cancelled" { return .cancelled }
        if outcome.kind == "rejected" { return .rejected }
        guard outcome.kind == "created", let message = outcome.message, UUID(uuidString: message)?.uuidString.lowercased() == message
        else { throw FeedError.corruptStorage }
        return .created(message)
    }

    private func deliveryStatus(phase: String?, row: ServerFeedForwardRow) throws -> FeedForwardDelivery.Status {
        switch (phase, try terminalStatus(row)) {
        case ("ready", nil): .ready
        case ("lookup", nil): .awaitingReceipt
        case ("accepted_unlocated", nil): .acceptedUnlocated
        case ("refetch_forward", nil): .awaitingMessage
        case ("settled_forward", .created(let message)): .created(message)
        case ("rejected", .rejected): .rejected
        case ("cancelled", .cancelled): .cancelled
        default: throw FeedError.corruptStorage
        }
    }

    private func projectForward(_ record: ServerFeedForwardBatch, id: UUID,
                                observed: [String: FeedForwardDelivery.Status] = [:]) async throws -> FeedForwardBatch {
        var deliveries = [FeedForwardDelivery]()
        for row in record.rows {
            let status: FeedForwardDelivery.Status
            if let terminal = try terminalStatus(row) { status = terminal }
            else {
                let current = try await advanceForward(batch: id, row: row, activity: ["kind": "inspect"])
                let persisted = try deliveryStatus(phase: current.kind, row: row)
                switch (persisted, observed[row.chat]) {
                case (.ready, .sourceOrRecipientChanged): status = .sourceOrRecipientChanged
                case (.awaitingMessage, .messageAccessDenied): status = .messageAccessDenied
                case (.awaitingMessage, .messageNotFound): status = .messageNotFound
                default: status = persisted
                }
            }
            deliveries.append(.init(chat: row.chat, status: status))
        }
        return FeedForwardBatch(id: id, deliveries: deliveries)
    }
}
