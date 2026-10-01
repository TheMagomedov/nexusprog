import Foundation

/// Coalesces a burst without postponing its first refresh. An invalidation
/// received during a request schedules one more pass rather than cancelling
/// the in-flight request or losing the newer invalidation.
@MainActor
final class RealtimeRefreshQueue<Key: Hashable> {
    typealias Operation = @MainActor (UUID, Int) async -> Void
    typealias Delay = @Sendable () async throws -> Void

    private struct Work {
        var attempt: Int
        var operation: Operation
    }

    private struct Entry {
        let generation: UUID
        var pending: Work?
        var task: Task<Void, Never>?
    }

    private let delay: Delay
    private var entries: [Key: Entry] = [:]

    init(delay: @escaping Delay = {
        try await Task.sleep(for: .milliseconds(160))
    }) {
        self.delay = delay
    }

    func enqueue(key: Key, attempt: Int, operation: @escaping Operation) {
        if var entry = entries[key] {
            entry.pending = Work(
                attempt: min(entry.pending?.attempt ?? attempt, attempt),
                operation: operation
            )
            entries[key] = entry
            return
        }
        let generation = UUID()
        entries[key] = Entry(
            generation: generation,
            pending: Work(attempt: attempt, operation: operation)
        )
        entries[key]?.task = Task { @MainActor [weak self] in
            await self?.drain(key: key, generation: generation)
        }
    }

    func authorizes(key: Key, generation: UUID) -> Bool {
        entries[key]?.generation == generation
    }

    func cancelAll() {
        for entry in entries.values { entry.task?.cancel() }
        entries.removeAll()
    }

    func beginCancellationBarrier() -> Task<Void, Never> {
        let tasks = entries.values.compactMap(\.task)
        cancelAll()
        return Task { for task in tasks { await task.value } }
    }

    func waitUntilIdle() async {
        let tasks = entries.values.compactMap(\.task)
        for task in tasks { await task.value }
    }

    private func drain(key: Key, generation: UUID) async {
        defer {
            if authorizes(key: key, generation: generation) {
                entries.removeValue(forKey: key)
            }
        }
        while !Task.isCancelled, authorizes(key: key, generation: generation) {
            do { try await delay() } catch { return }
            guard !Task.isCancelled,
                  authorizes(key: key, generation: generation),
                  let work = entries[key]?.pending else { return }
            entries[key]?.pending = nil
            await work.operation(generation, work.attempt)
            guard entries[key]?.pending != nil else { return }
        }
    }
}
