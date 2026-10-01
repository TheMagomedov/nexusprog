/// Serializes asynchronous camera operations while coalescing UI intent.
/// A disabled RTP track alone does not stop hardware capture. This owner also
/// waits for a suspended start before stopping, so close cannot leak a camera
/// that finishes starting after the call has already ended.
actor CallCameraCaptureLifecycle {
    private let start: @Sendable () async throws -> Void
    private let stop: @Sendable () async -> Void
    private(set) var desiredEnabled = false
    private var isRunning = false
    private(set) var isClosed = false
    private var revision: UInt64 = 0
    private var latestOwnerRevision: UInt64?
    private var reconciliation: Task<Void, Never>?

    init(
        start: @escaping @Sendable () async throws -> Void,
        stop: @escaping @Sendable () async -> Void
    ) {
        self.start = start
        self.stop = stop
    }

    /// True only when this request still owns the settled hardware state.
    func setEnabled(_ enabled: Bool, ownerRevision: UInt64? = nil) async -> Bool {
        guard !isClosed else { return false }
        // The peer actor stamps intent before hopping to this actor. An older
        // call or its cancellation cleanup cannot overtake a newer command.
        if let ownerRevision {
            guard latestOwnerRevision.map({ ownerRevision >= $0 }) ?? true else {
                return false
            }
            latestOwnerRevision = ownerRevision
        }
        revision &+= 1
        let request = revision
        desiredEnabled = enabled && !Task.isCancelled
        let task = reconcileIfNeeded()
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            Task { await self.cancel(request: request) }
        }
        if Task.isCancelled {
            // Await cleanup even if the cancellation-handler task has not
            // reached the actor yet. A newer request is never revoked here.
            await cancel(request: request)
            if let reconciliation { await reconciliation.value }
            return false
        }
        return !isClosed && revision == request && isRunning == enabled
    }

    func close() async {
        if !isClosed {
            isClosed = true
            revision &+= 1
            desiredEnabled = false
        }
        await reconcileIfNeeded().value
    }

    private func cancel(request: UInt64) async {
        guard !isClosed, revision == request else { return }
        revision &+= 1
        desiredEnabled = false
        await reconcileIfNeeded().value
    }

    private func reconcileIfNeeded() -> Task<Void, Never> {
        if let reconciliation { return reconciliation }
        let task = Task { await reconcile() }
        reconciliation = task
        return task
    }

    private func reconcile() async {
        while desiredEnabled != isRunning {
            if desiredEnabled {
                let startRevision = revision
                do {
                    try await start()
                    isRunning = true
                } catch {
                    // A platform start may fail after partial configuration.
                    // Finish its cleanup before considering any newer intent.
                    await stop()
                    isRunning = false
                    if revision == startRevision { desiredEnabled = false }
                }
            } else {
                await stop()
                isRunning = false
            }
        }
        reconciliation = nil
    }
}
