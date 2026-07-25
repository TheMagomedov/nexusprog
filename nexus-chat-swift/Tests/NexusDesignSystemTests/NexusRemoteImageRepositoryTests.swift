import Foundation
import Testing
@testable import NexusDesignSystem

@Suite("Remote image repository")
struct NexusRemoteImageRepositoryTests {
    @Test("A coalesced transfer survives one waiter and cancels at the last")
    func coalescedLastWaiterCancellation() async throws {
        let transport = ControlledRemoteImageTransport()
        let gate = NexusRemoteImageDownloadAdmissionGate(
            maximumConcurrentDownloads: 5
        )
        let repository = NexusRemoteImageRepository(
            admissionGate: gate,
            loader: { url, _ in
                try await transport.load(url)
            }
        )
        let url = try #require(URL(
            string: "https://cdn.nexus-corp.ru/static/media/coalesced.jpg"
        ))

        let first = Task { try await repository.data(for: url) }
        #expect(await eventually {
            let startedCount = await transport.startedCount
            let waiterCount = await repository.inFlightWaiterCount(for: url)
            return startedCount == 1 && waiterCount == 1
        })

        let second = Task { try await repository.data(for: url) }
        #expect(await eventually {
            await repository.inFlightWaiterCount(for: url) == 2
        })
        #expect(await transport.startedCount == 1)

        first.cancel()
        await requireCancellation(first)
        #expect(await eventually {
            await repository.inFlightWaiterCount(for: url) == 1
        })
        #expect(await transport.cancelledCount == 0)
        #expect(await gate.snapshot().activeCount == 1)

        second.cancel()
        await requireCancellation(second)
        #expect(await eventually {
            let requestCount = await repository.inFlightRequestCount()
            let cancelledCount = await transport.cancelledCount
            let snapshot = await gate.snapshot()
            return requestCount == 0
                && cancelledCount == 1
                && snapshot == .init(
                    activeCount: 0,
                    waitingCount: 0
                )
        })

        // The cancelled transfer cannot leave either a cache entry or an
        // in-flight tombstone. A new consumer must start a new transport.
        let replacement = Task { try await repository.data(for: url) }
        #expect(await eventually { await transport.startedCount == 2 })
        replacement.cancel()
        await requireCancellation(replacement)
        #expect(await eventually {
            let cancelledCount = await transport.cancelledCount
            let requestCount = await repository.inFlightRequestCount()
            return cancelledCount == 2 && requestCount == 0
        })
    }

    @Test("Five distinct downloads bound admission and cancelled waiters vanish")
    func distinctDownloadAdmissionCancellation() async throws {
        let transport = ControlledRemoteImageTransport()
        let gate = NexusRemoteImageDownloadAdmissionGate(
            maximumConcurrentDownloads: 5
        )
        let repository = NexusRemoteImageRepository(
            admissionGate: gate,
            loader: { url, _ in
                try await transport.load(url)
            }
        )
        let urls = try (0..<12).map { index in
            try #require(URL(
                string:
                    "https://cdn.nexus-corp.ru/static/media/\(index).jpg"
            ))
        }
        let requests = urls.map { url in
            (url, Task { try await repository.data(for: url) })
        }

        #expect(await eventually {
            let requestCount = await repository.inFlightRequestCount()
            let startedCount = await transport.startedCount
            let snapshot = await gate.snapshot()
            return requestCount == urls.count
                && startedCount == 5
                && snapshot == .init(
                    activeCount: 5,
                    waitingCount: urls.count - 5
                )
        })

        let started = await transport.startedURLs
        let blocked = requests.filter { !started.contains($0.0) }
        #expect(blocked.count == urls.count - 5)
        for (_, task) in blocked { task.cancel() }
        for (_, task) in blocked { await requireCancellation(task) }

        #expect(await eventually {
            let requestCount = await repository.inFlightRequestCount()
            let snapshot = await gate.snapshot()
            return requestCount == 5
                && snapshot == .init(
                    activeCount: 5,
                    waitingCount: 0
                )
        })
        #expect(await transport.startedCount == 5)
        #expect(await transport.cancelledCount == 0)

        let active = requests.filter { started.contains($0.0) }
        for (_, task) in active { task.cancel() }
        for (_, task) in active { await requireCancellation(task) }
        #expect(await eventually {
            let requestCount = await repository.inFlightRequestCount()
            let cancelledCount = await transport.cancelledCount
            let snapshot = await gate.snapshot()
            return requestCount == 0
                && cancelledCount == 5
                && snapshot == .init(
                    activeCount: 0,
                    waitingCount: 0
                )
        })
    }

    @Test("A cancelled waiter admitted during the race releases its permit")
    func cancelledAdmittedWaiterReleasesPermit() async throws {
        let waiterID = UUID()
        let probe = AdmissionRaceProbe(watchedID: waiterID)
        let gate = NexusRemoteImageDownloadAdmissionGate(
            maximumConcurrentDownloads: 1,
            admissionHook: { id in
                await probe.pauseIfWatched(id)
            }
        )
        let holderID = UUID()
        try await gate.acquire(holderID)

        let racedWaiter = Task { try await gate.acquire(waiterID) }
        #expect(await eventually {
            await gate.snapshot() == .init(
                activeCount: 1,
                waitingCount: 1
            )
        })

        await gate.release(holderID)
        #expect(await eventually { await probe.isPaused })
        racedWaiter.cancel()
        await probe.resume()
        await requireVoidCancellation(racedWaiter)
        #expect(await eventually {
            await gate.snapshot() == .init(
                activeCount: 0,
                waitingCount: 0
            )
        })

        // A leaked permit would leave this request queued forever.
        let nextID = UUID()
        let next = Task { try await gate.acquire(nextID) }
        let nextWasAdmitted = await eventually {
            await gate.snapshot() == .init(
                activeCount: 1,
                waitingCount: 0
            )
        }
        #expect(nextWasAdmitted)
        if nextWasAdmitted {
            await gate.release(nextID)
        } else {
            next.cancel()
        }
        _ = await next.result
        #expect(await gate.snapshot() == .init(
            activeCount: 0,
            waitingCount: 0
        ))
    }
}

private actor ControlledRemoteImageTransport {
    private struct Pending {
        let url: URL
        let continuation: CheckedContinuation<Data, any Error>
    }

    private var pending: [UUID: Pending] = [:]
    private(set) var startedURLs: Set<URL> = []
    private(set) var startedCount = 0
    private(set) var cancelledCount = 0

    func load(_ url: URL) async throws -> Data {
        let id = UUID()
        startedCount += 1
        startedURLs.insert(url)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<Data, any Error>) in
                if Task.isCancelled {
                    cancelledCount += 1
                    continuation.resume(throwing: CancellationError())
                } else {
                    pending[id] = Pending(
                        url: url,
                        continuation: continuation
                    )
                }
            }
        } onCancel: {
            Task { await self.cancel(id) }
        }
    }

    private func cancel(_ id: UUID) {
        guard let value = pending.removeValue(forKey: id) else { return }
        _ = value.url
        cancelledCount += 1
        value.continuation.resume(throwing: CancellationError())
    }
}

private actor AdmissionRaceProbe {
    private let watchedID: UUID
    private var paused = false
    private var continuation: CheckedContinuation<Void, Never>?

    init(watchedID: UUID) {
        self.watchedID = watchedID
    }

    var isPaused: Bool { paused }

    func pauseIfWatched(_ id: UUID) async {
        guard id == watchedID else { return }
        paused = true
        await withCheckedContinuation {
            (continuation: CheckedContinuation<Void, Never>) in
            self.continuation = continuation
        }
        paused = false
    }

    func resume() {
        continuation?.resume()
        continuation = nil
    }
}

private func requireCancellation(
    _ task: Task<Data, any Error>,
    sourceLocation: SourceLocation = #_sourceLocation
) async {
    do {
        _ = try await task.value
        Issue.record(
            "Expected cancellation",
            sourceLocation: sourceLocation
        )
    } catch is CancellationError {
        return
    } catch {
        Issue.record(
            "Expected CancellationError, received \(error)",
            sourceLocation: sourceLocation
        )
    }
}

private func requireVoidCancellation(
    _ task: Task<Void, any Error>,
    sourceLocation: SourceLocation = #_sourceLocation
) async {
    do {
        try await task.value
        Issue.record(
            "Expected cancellation",
            sourceLocation: sourceLocation
        )
    } catch is CancellationError {
        return
    } catch {
        Issue.record(
            "Expected CancellationError, received \(error)",
            sourceLocation: sourceLocation
        )
    }
}

private func eventually(
    attempts: Int = 10_000,
    _ condition: @escaping @Sendable () async -> Bool
) async -> Bool {
    for _ in 0..<attempts {
        if await condition() { return true }
        await Task.yield()
    }
    return false
}
