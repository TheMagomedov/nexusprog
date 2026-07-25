#if os(iOS) && canImport(CallKit)
import CallKit
import Foundation

/// Thin iOS adapter. CXProvider delegate ownership remains in the app target;
/// it forwards actions into CallCoordinator using CXAnswerActionCompletion.
public final class NexusCallKitReporter: CallKitReporting, @unchecked Sendable {
    private let provider: CXProvider
    private let onEnded: @Sendable (
        CallID,
        UUID,
        CallTerminalDisposition
    ) async -> Void

    public init(
        provider: CXProvider,
        onEnded: @escaping @Sendable (
            CallID,
            UUID,
            CallTerminalDisposition
        ) async -> Void = { _, _, _ in }
    ) {
        self.provider = provider
        self.onEnded = onEnded
    }

    public func reportIncoming(_ call: CallKitIncomingCall) async throws {
        let update = CXCallUpdate()
        update.remoteHandle = CXHandle(type: .generic, value: call.callerID.rawValue)
        update.hasVideo = call.hasVideo
        try await withCheckedThrowingContinuation {
            (continuation: CheckedContinuation<Void, any Error>) in
            provider.reportNewIncomingCall(with: call.uuid, update: update) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    public func reportOutgoingStartedConnecting(uuid: UUID, at date: Date) async {
        provider.reportOutgoingCall(
            with: uuid,
            startedConnectingAt: date
        )
    }

    public func reportOutgoingConnected(
        callID _: CallID,
        uuid: UUID,
        at date: Date
    ) async {
        provider.reportOutgoingCall(with: uuid, connectedAt: date)
    }

    public func reportEnded(
        callID: CallID,
        uuid: UUID,
        at date: Date,
        disposition: CallTerminalDisposition
    ) async {
        provider.reportCall(
            with: uuid,
            endedAt: date,
            reason: disposition.cxReason
        )
        await onEnded(callID, uuid, disposition)
    }
}

/// Idempotent completion wrapper prevents a terminal race from completing a
/// CXAnswerCallAction twice.
public final class CXAnswerActionCompletion: CallAnswerActionCompleting,
    @unchecked Sendable
{
    private enum CompletionState { case pending, fulfilled, failed }

    private let action: CXAnswerCallAction
    private let lock = NSLock()
    private var state: CompletionState = .pending

    public init(action: CXAnswerCallAction) {
        self.action = action
    }

    public func fulfill() async {
        guard transition(to: .fulfilled) else { return }
        action.fulfill()
    }

    public func fail() async {
        guard transition(to: .failed) else { return }
        action.fail()
    }

    private func transition(to newState: CompletionState) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard case .pending = state else { return false }
        state = newState
        return true
    }
}

private extension CallTerminalDisposition {
    var cxReason: CXCallEndedReason {
        switch self {
        case .remoteEnded: .remoteEnded
        case .unanswered: .unanswered
        case .declinedElsewhere: .declinedElsewhere
        case .answeredElsewhere: .answeredElsewhere
        case .failed: .failed
        }
    }
}
#endif
