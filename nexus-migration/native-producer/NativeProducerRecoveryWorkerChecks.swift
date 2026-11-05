@main struct WorkerChecks {
    static func wait(_ seconds: Double, _ predicate: () -> Bool) {
        let deadline = Date().addingTimeInterval(seconds)
        while !predicate() {
            precondition(Date() < deadline, "condition did not become true")
            Thread.sleep(forTimeInterval: 0.01)
        }
    }
    static func main() {
        let state = HarnessState()
        var account: Account? = Account(state)
        weak let lifetime = account
        nexusStartProducerPreparationRecovery(account: account!, operationIDs: ["photo1", "photo2", "ready"])
        wait(3) { state.read { $0.fetched == 1 && $0.projected == ["ready"] } }
        // The actual attempt deadline is five seconds. Missing media must not
        // cancel the long transfer when that observer reaches its deadline.
        Thread.sleep(forTimeInterval: 5.5)
        precondition(state.read { $0.fetched == 1 && $0.cancelled == 0 && $0.projected == ["ready"] })
        account = nil
        wait(3) { lifetime == nil }
        wait(3) { state.read { $0.cancelled == 1 } }
        // Simulate late source delivery after cancellation: dead Account stays
        // dead, no follow-on send can reappear from retained source callbacks.
        let subscribers = state.read { $0.retainedSubscribers }
        for subscriber in subscribers { subscriber.putNext(1); subscriber.putCompletion() }
        Thread.sleep(forTimeInterval: 0.1)
        precondition(state.read { $0.projected == ["ready"] && $0.cancelled == 1 })
        let wakeState = HarnessState()
        var wakeAccount: Account? = Account(wakeState)
        nexusStartProducerPreparationRecovery(account: wakeAccount!, operationIDs: ["photo1", "photo2"])
        wait(3) { wakeState.read { $0.fetched == 1 } }
        Thread.sleep(forTimeInterval: 5.5)
        let fetches = wakeState.read { value -> [Subscriber<Int, FetchError>] in
            value.resourceReady = true
            return value.fetchSubscribers
        }
        for fetch in fetches { fetch.putCompletion() }
        // A completed asset wakes deferred sends immediately; no 30s wait.
        wait(3) { wakeState.read { Set($0.projected) == Set(["photo1", "photo2"]) && $0.projected.count == 2 } }
        wakeAccount = nil
        print("PASS: actual producer worker weak Account lifetime, independent ready send, shared fetch, timeout persistence, late completion and asset-ready wake")
    }
}
