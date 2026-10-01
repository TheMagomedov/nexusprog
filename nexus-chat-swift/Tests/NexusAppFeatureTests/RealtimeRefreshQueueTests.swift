import Foundation
import Testing
@testable import NexusAppFeature

@Suite("Bounded realtime refreshes")
@MainActor
struct RealtimeRefreshQueueTests {
    @Test("continuous hints do not reset the first refresh deadline")
    func burstUsesOneDelayAndOneRequest() async throws {
        let delay = RefreshQueueGate()
        let queue = RealtimeRefreshQueue<String>(delay: { await delay.wait() })
        var calls = 0
        queue.enqueue(key: "chat", attempt: 0) { _, _ in calls += 1 }
        try await eventually { delay.waitingCount == 1 }
        for _ in 0..<100 {
            queue.enqueue(key: "chat", attempt: 0) { _, _ in calls += 1 }
            await Task.yield()
        }
        #expect(delay.waitingCount == 1)
        delay.release()
        await queue.waitUntilIdle()
        #expect(calls == 1)
    }

    @Test("hints during a request produce one sequential follow-up")
    func activeRequestIsNotCancelled() async throws {
        let network = RefreshQueueGate()
        let queue = RealtimeRefreshQueue<String>(delay: {})
        var calls = 0
        var firstWasCancelled = false
        queue.enqueue(key: "chat", attempt: 0) { _, _ in
            calls += 1
            await network.wait()
            firstWasCancelled = Task.isCancelled
        }
        try await eventually { network.waitingCount == 1 }
        for _ in 0..<100 {
            queue.enqueue(key: "chat", attempt: 0) { _, _ in calls += 1 }
        }
        #expect(calls == 1)
        network.release()
        await queue.waitUntilIdle()
        #expect(calls == 2)
        #expect(!firstWasCancelled)
    }

    @Test("a new event resets the CAS retry budget in the queued pass")
    func freshHintWinsOverRetryAttempt() async throws {
        let delay = RefreshQueueGate()
        let queue = RealtimeRefreshQueue<String>(delay: { await delay.wait() })
        var attempt: Int?
        queue.enqueue(key: "chat", attempt: 2) { _, value in attempt = value }
        queue.enqueue(key: "chat", attempt: 0) { _, value in attempt = value }
        queue.enqueue(key: "chat", attempt: 1) { _, value in attempt = value }
        try await eventually { delay.waitingCount == 1 }
        delay.release()
        await queue.waitUntilIdle()
        #expect(attempt == 0)
    }

    @Test("logout revokes the active generation and joins a cancellation-resistant request")
    func cancellationBarrier() async throws {
        let network = RefreshQueueGate()
        let queue = RealtimeRefreshQueue<String>(delay: {})
        var oldGeneration: UUID?
        var followupCalls = 0
        queue.enqueue(key: "chat", attempt: 0) { generation, _ in
            oldGeneration = generation
            await network.wait()
        }
        try await eventually { network.waitingCount == 1 }
        queue.enqueue(key: "chat", attempt: 0) { _, _ in followupCalls += 1 }
        let barrier = queue.beginCancellationBarrier()
        #expect(!queue.authorizes(key: "chat", generation: try #require(oldGeneration)))
        // A new login may use the same key; the old completion must not erase it.
        queue.enqueue(key: "chat", attempt: 0) { _, _ in followupCalls += 10 }
        await queue.waitUntilIdle()
        network.release()
        await barrier.value
        #expect(followupCalls == 10)
    }

    private func eventually(_ condition: () -> Bool) async throws {
        for _ in 0..<10_000 {
            if condition() { return }
            await Task.yield()
        }
        throw RefreshQueueTestError.timedOut
    }
}

private enum RefreshQueueTestError: Error { case timedOut }

@MainActor
private final class RefreshQueueGate {
    private var waiters: [CheckedContinuation<Void, Never>] = []
    var waitingCount: Int { waiters.count }

    func wait() async {
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        let current = waiters
        waiters.removeAll()
        for waiter in current { waiter.resume() }
    }
}
