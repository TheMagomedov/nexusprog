import Foundation

@main struct RecoveryScheduleChecks {
    static func require(_ condition: @autoclosure () -> Bool, _ message: String) {
        if !condition() { fatalError(message) }
    }
    static func main() {
        var schedule = NexusProducerRecoverySchedule(operationIDs: ["missing-photo", "ready-text", "later-ready", "ready-text"], limit: 2)
        let first = schedule.claim()
        require(first.map { $0.0 } == ["missing-photo", "ready-text"], "independent initial slots")
        require(schedule.claim().isEmpty, "bounded concurrency")
        require(schedule.finish(first[1].0, token: first[1].1, retry: false), "ready text completes while photo waits")
        let next = schedule.claim()
        require(next.map { $0.0 } == ["later-ready"], "missing asset does not block later ready work")
        require(schedule.finish(next[0].0, token: next[0].1, retry: false), "later work completes")
        require(!schedule.passFinished, "unresolved attempt is not successful")
        require(schedule.finish(first[0].0, token: first[0].1, retry: true), "bounded deferred outcome releases slot")
        require(schedule.needsRetry, "durable deferred operation retries")
        schedule.retryDeferred()
        let retry = schedule.claim()
        require(retry.map { $0.0 } == ["missing-photo"], "same operation only, no new send")
        require(retry[0].1 != first[0].1, "new attempt token")
        require(!schedule.finish(first[0].0, token: first[0].1, retry: false), "late success from prior attempt is ignored")
        require(schedule.claim().isEmpty, "late callback cannot release current slot")
        require(!schedule.finish("unowned", token: retry[0].1, retry: false), "unowned completion ignored")
        require(schedule.finish(retry[0].0, token: retry[0].1, retry: false), "owned receipt completes retry")
        require(schedule.passFinished && !schedule.needsRetry, "timer disarms when no pending work remains")
        schedule.retryDeferred()
        require(schedule.claim().isEmpty, "finished work not restarted")

        var cancelled = NexusProducerRecoverySchedule(operationIDs: ["one", "two", "three"], limit: 1)
        let active = cancelled.claim()[0]
        cancelled.dispose()
        require(cancelled.disposed, "account lifetime disposed")
        require(!cancelled.finish(active.0, token: active.1, retry: true), "late callback after disposal ignored")
        cancelled.retryDeferred()
        require(cancelled.claim().isEmpty && !cancelled.needsRetry, "disposed lifetime starts no jobs or timer")
        cancelled.dispose()
        require(cancelled.claim().isEmpty, "disposal idempotent")

        var allDeferred = NexusProducerRecoverySchedule(operationIDs: (0..<11).map(String.init), limit: 4)
        var observed: [String] = []
        while !allDeferred.passFinished {
            let jobs = allDeferred.claim()
            require(!jobs.isEmpty && jobs.count <= 4, "each pending batch is bounded")
            for (operation, token) in jobs {
                observed.append(operation)
                require(allDeferred.finish(operation, token: token, retry: true), "defer remains pending")
            }
        }
        require(observed == (0..<11).map(String.init), "deferred items cannot monopolize slots")
        require(allDeferred.needsRetry, "all pending operations retained")
        allDeferred.retryDeferred()
        let firstRetry = allDeferred.claim()
        require(firstRetry.map { $0.0 } == ["0", "1", "2", "3"], "retry has original immutable operation identities")
        print("PASS: producer recovery scheduling, deferred work, cancellation and late callback fences")
    }
}
