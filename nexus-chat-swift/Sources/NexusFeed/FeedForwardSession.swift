import Foundation
import Observation

@MainActor @Observable public final class FeedForwardSession {
    public let source: FeedForwardPayload.Source
    public private(set) var review: FeedForwardReview?
    public private(set) var batch: FeedForwardBatch?
    public private(set) var selected = Set<String>()
    public private(set) var busy = false
    public private(set) var error: String?
    public var commentary = ""
    private let gesture = UUID()
    private weak var store: NexusFeedStore?
    private let repository: any FeedServerForwarding

    init(source: FeedForwardPayload.Source, store: NexusFeedStore, repository: any FeedServerForwarding) {
        self.source = source; self.store = store; self.repository = repository
    }

    private func active() throws {
        guard store?.isRevoked == false, !Task.isCancelled else { throw FeedError.sessionChanged }
    }

    private func run(_ action: () async throws -> Void) async {
        guard !busy else { return }
        busy = true; error = nil
        defer { busy = false }
        do { try active(); try await action() }
        catch {
            let failure = error as? FeedForwardSourceFailure
            if let failure { store?.invalidateForwardSource(source, failure: failure) }
            store?.handleForwardError(error)
            if store?.isRevoked != false || Task.isCancelled {
                review = nil; batch = nil; selected.removeAll(); commentary = ""
            } else {
                if let reason = failure?.reason ?? (error as? FeedError), [.permissionDenied, .notFound, .staleCursor].contains(reason) {
                    review = nil; selected.removeAll()
                }
                self.error = (failure?.reason ?? error as? FeedError ?? .unavailable).localizedDescription
            }
        }
    }

    public func load() async {
        await run {
            review = nil
            let existing = try await repository.existingForward(source)
            try active()
            batch = existing
            let fresh = try await repository.reviewForward(source)
            try active()
            review = fresh
            selected.formIntersection(Set(fresh.recipients.map(\.id)))
        }
    }

    public func select(_ chat: String) {
        guard !busy, store?.isRevoked == false, batch == nil, review?.recipients.contains(where: { $0.id == chat }) == true else { return }
        if selected.contains(chat) { selected.remove(chat) }
        else if selected.count < 200 { selected.insert(chat) }
    }

    public func send() async {
        guard store?.forwardContent(for: source, locale: .current) != nil,
              let review, batch == nil, !selected.isEmpty, commentary.unicodeScalars.count <= 4000,
              commentary.utf8.count <= 16_000 else { return }
        let targets = review.recipients.filter { selected.contains($0.id) }
        let caption = commentary.isEmpty ? nil : commentary
        await run {
            do {
                let sent = try await repository.sendForward(source, to: targets, commentary: caption, batch: gesture)
                try active(); batch = sent
                await store?.reloadForwardHistoryFlag()
            } catch {
                if let saved = try? await repository.existingForward(source) {
                    try active(); batch = saved
                    await store?.reloadForwardHistoryFlag()
                }
                throw error
            }
        }
    }

    public func check() async {
        guard let batch else { return }
        await run {
            let recent = try await repository.refreshForward(batch.id)
            try active(); self.batch = recent
        }
    }

    public func retryReady() async {
        guard let batch, let review else { return }
        let ready = Set(batch.deliveries.filter { $0.status == .ready }.map(\.id))
        let targets = review.recipients.filter { ready.contains($0.id) }
        guard !targets.isEmpty else { return }
        await run {
            let result = try await repository.retryForward(batch.id, source: source, to: targets)
            try active(); self.batch = result
        }
    }

    public func cancelUnsent() async {
        guard let batch, !batch.isComplete else { return }
        await run {
            let recent = try await repository.cancelUnsentForward(batch.id)
            try active(); self.batch = recent
        }
    }

    public func acknowledge() async -> Bool {
        guard let batch, batch.isComplete else { return false }
        var finished = false
        await run {
            try await repository.finishForward(batch.id)
            try active(); finished = true
            await store?.reloadForwardHistoryFlag()
        }
        return finished
    }
}

public extension NexusFeedStore {
    func forwardSession(for source: FeedForwardPayload.Source) -> FeedForwardSession? {
        guard let repository = serverForwarding, permitsServerForward,
              forwardContent(for: source, locale: .current) != nil else { return nil }
        return FeedForwardSession(source: source, store: self, repository: repository)
    }
}
