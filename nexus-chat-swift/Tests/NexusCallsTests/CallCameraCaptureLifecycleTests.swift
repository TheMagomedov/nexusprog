import Testing
@testable import NexusCalls

@Suite("Call camera capture ownership")
struct CallCameraCaptureLifecycleTests {
    @Test("Off stops hardware and on restarts it without overlapping operations")
    func togglesStopAndRestartCapture() async {
        let driver = CameraDriverProbe()
        let capture = makeCapture(driver)
        #expect(await capture.setEnabled(true))
        #expect(await capture.setEnabled(false))
        #expect(await capture.setEnabled(true))
        await capture.close()
        #expect(await driver.events == ["start", "started", "stop", "stopped", "start", "started", "stop", "stopped"])
        #expect(await driver.maximumConcurrentOperations == 1)
        #expect(await driver.isRunning == false)
    }

    @Test("Off during a suspended start waits, then stops the same capturer")
    func disableDuringStart() async throws {
        let driver = CameraDriverProbe(pauseStart: true)
        let capture = makeCapture(driver)
        let starting = Task { await capture.setEnabled(true) }
        await driver.waitForStart()
        let disabling = Task { await capture.setEnabled(false) }
        try await waitForCameraCondition { await !capture.desiredEnabled }
        #expect(await driver.events == ["start"])
        await driver.completeStart()
        #expect(await starting.value == false)
        #expect(await disabling.value)
        #expect(await driver.events == ["start", "started", "stop", "stopped"])
        #expect(await driver.maximumConcurrentOperations == 1)
    }

    @Test("Close during startup owns cleanup and permanently rejects reactivation")
    func closeDuringStart() async throws {
        let driver = CameraDriverProbe(pauseStart: true)
        let capture = makeCapture(driver)
        let starting = Task { await capture.setEnabled(true) }
        await driver.waitForStart()
        let closing = Task { await capture.close() }
        try await waitForCameraCondition { await capture.isClosed }
        #expect(await driver.events == ["start"])
        #expect(await capture.setEnabled(true) == false)
        await driver.completeStart()
        await closing.value
        #expect(await starting.value == false)
        await capture.close()
        #expect(await driver.events == ["start", "started", "stop", "stopped"])
        #expect(await driver.isRunning == false)
    }

    @Test("A cancelled startup stops capture even when the platform callback arrives late")
    func cancellationDuringStart() async throws {
        let driver = CameraDriverProbe(pauseStart: true)
        let capture = makeCapture(driver)
        let starting = Task { await capture.setEnabled(true) }
        await driver.waitForStart()
        starting.cancel()
        try await waitForCameraCondition { await !capture.desiredEnabled }
        await driver.completeStart()
        #expect(await starting.value == false)
        #expect(await driver.isRunning == false)
        #expect(await driver.events == ["start", "started", "stop", "stopped"])
    }

    @Test("Latest intent replaces rapid off/on requests while one start is pending")
    func rapidChangesCoalesce() async throws {
        let driver = CameraDriverProbe(pauseStart: true)
        let capture = makeCapture(driver)
        let original = Task { await capture.setEnabled(true) }
        await driver.waitForStart()
        let off = Task { await capture.setEnabled(false) }
        try await waitForCameraCondition { await !capture.desiredEnabled }
        let on = Task { await capture.setEnabled(true) }
        try await waitForCameraCondition { await capture.desiredEnabled }
        // Cancelling an obsolete caller must not cancel the newer on request.
        original.cancel()
        await driver.completeStart()
        #expect(await original.value == false)
        #expect(await off.value == false)
        #expect(await on.value)
        #expect(await driver.events == ["start", "started"])
        await capture.close()
    }

    @Test("A failed start is cleaned once and an explicit later request can retry")
    func failedStartIsCleanedBeforeRetry() async {
        let driver = CameraDriverProbe(failStart: true)
        let capture = makeCapture(driver)
        #expect(await capture.setEnabled(true) == false)
        #expect(await driver.events == ["start", "failed", "stop", "stopped"])
        #expect(await capture.setEnabled(true))
        #expect(await driver.maximumConcurrentOperations == 1)
        await capture.close()
        #expect(await driver.isRunning == false)
    }

    @Test("Reactivation waits for an in-flight stop before starting again")
    func enableDuringStop() async throws {
        let driver = CameraDriverProbe(pauseStop: true)
        let capture = makeCapture(driver)
        #expect(await capture.setEnabled(true))
        let off = Task { await capture.setEnabled(false) }
        await driver.waitForStop()
        let on = Task { await capture.setEnabled(true) }
        try await waitForCameraCondition { await capture.desiredEnabled }
        #expect(await driver.events == ["start", "started", "stop"])
        await driver.completeStop()
        #expect(await off.value == false)
        #expect(await on.value)
        #expect(await driver.maximumConcurrentOperations == 1)
        #expect(await driver.events == ["start", "started", "stop", "stopped", "start", "started"])
        await capture.close()
    }

    @Test("Cancelled request does not return before its delayed stop finishes")
    func cancelledRequestAwaitsStop() async throws {
        let driver = CameraDriverProbe(pauseStart: true, pauseStop: true)
        let capture = makeCapture(driver)
        let request = Task {
            let result = await capture.setEnabled(true)
            await driver.recordRequestReturned()
            return result
        }
        await driver.waitForStart()
        request.cancel()
        try await waitForCameraCondition { await !capture.desiredEnabled }
        await driver.completeStart()
        await driver.waitForStop()
        #expect(await driver.didRequestReturn == false)
        await driver.completeStop()
        #expect(await request.value == false)
        #expect(await driver.isRunning == false)
    }

    @Test("An already cancelled caller can still stop a successfully started camera")
    func cancelledOwnerCanStopCapture() async {
        let driver = CameraDriverProbe()
        let capture = makeCapture(driver)
        #expect(await capture.setEnabled(true))
        let stopping = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await capture.setEnabled(false)
        }
        #expect(await stopping.value == false)
        #expect(await driver.isRunning == false)
        #expect(await driver.events == ["start", "started", "stop", "stopped"])
    }

    @Test("A stale actor hop or cancelled owner's cleanup cannot stop newer capture")
    func ownerRevisionRejectsLateCleanup() async {
        let driver = CameraDriverProbe()
        let capture = makeCapture(driver)
        #expect(await capture.setEnabled(true, ownerRevision: 2))
        #expect(await capture.setEnabled(false, ownerRevision: 1) == false)
        #expect(await driver.events == ["start", "started"])
        #expect(await capture.setEnabled(false, ownerRevision: 2))
        #expect(await driver.isRunning == false)
    }

    private func makeCapture(_ driver: CameraDriverProbe) -> CallCameraCaptureLifecycle {
        CallCameraCaptureLifecycle(
            start: { try await driver.start() },
            stop: { await driver.stop() }
        )
    }
}

private actor CameraDriverProbe {
    private(set) var events: [String] = []
    private(set) var maximumConcurrentOperations = 0
    private(set) var isRunning = false
    private(set) var didRequestReturn = false
    private var concurrentOperations = 0
    private var pauseStart: Bool
    private var pauseStop: Bool
    private var failStart: Bool
    private var startCompletion: CheckedContinuation<Void, Never>?
    private var startObservers: [CheckedContinuation<Void, Never>] = []
    private var stopCompletion: CheckedContinuation<Void, Never>?
    private var stopObservers: [CheckedContinuation<Void, Never>] = []

    init(pauseStart: Bool = false, pauseStop: Bool = false, failStart: Bool = false) {
        self.pauseStart = pauseStart
        self.pauseStop = pauseStop
        self.failStart = failStart
    }

    func start() async throws {
        concurrentOperations += 1
        maximumConcurrentOperations = max(maximumConcurrentOperations, concurrentOperations)
        defer { concurrentOperations -= 1 }
        events.append("start")
        for observer in startObservers { observer.resume() }
        startObservers.removeAll()
        if pauseStart {
            await withCheckedContinuation { startCompletion = $0 }
            pauseStart = false
        }
        if failStart {
            failStart = false
            events.append("failed")
            throw CameraProbeFailure.failed
        }
        isRunning = true
        events.append("started")
    }

    func stop() async {
        concurrentOperations += 1
        maximumConcurrentOperations = max(maximumConcurrentOperations, concurrentOperations)
        events.append("stop")
        for observer in stopObservers { observer.resume() }
        stopObservers.removeAll()
        if pauseStop {
            await withCheckedContinuation { stopCompletion = $0 }
            pauseStop = false
        }
        isRunning = false
        events.append("stopped")
        concurrentOperations -= 1
    }

    func waitForStart() async {
        if !events.isEmpty { return }
        await withCheckedContinuation { startObservers.append($0) }
    }

    func completeStart() {
        startCompletion?.resume()
        startCompletion = nil
    }

    func waitForStop() async {
        if events.contains("stop") { return }
        await withCheckedContinuation { stopObservers.append($0) }
    }

    func completeStop() {
        stopCompletion?.resume()
        stopCompletion = nil
    }

    func recordRequestReturned() { didRequestReturn = true }
}

private enum CameraProbeFailure: Error { case failed, timedOut }

private func waitForCameraCondition(
    _ condition: @Sendable () async -> Bool
) async throws {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: .seconds(2))
    while clock.now < deadline {
        if await condition() { return }
        await Task.yield()
    }
    throw CameraProbeFailure.timedOut
}
