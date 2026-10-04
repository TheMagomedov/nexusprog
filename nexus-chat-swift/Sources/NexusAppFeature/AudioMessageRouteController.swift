import Foundation
import NexusCore
import NexusDomain

/// Owns an explicit mini-player navigation request. A resolver may ignore
/// cancellation, so both task cancellation and request identity guard delivery.
@MainActor
final class AudioMessageRouteController {
    enum Failure: Equatable {
        case accessUnavailable
        case temporary
    }

    private var requestID: UUID?
    private var task: Task<Void, Never>?

    @discardableResult
    func open(
        resolve: @escaping @MainActor () async throws -> ChatSummary,
        isAuthorized: @escaping @MainActor () -> Bool,
        onOpen: @escaping @MainActor (ChatSummary) -> Void,
        onFailure: @escaping @MainActor (Failure) -> Void
    ) -> Task<Void, Never>? {
        cancel()
        guard isAuthorized() else { return nil }
        let id = UUID()
        requestID = id
        task = Task { @MainActor [weak self] in
            let result: Result<ChatSummary, any Error>
            do { result = .success(try await resolve()) }
            catch { result = .failure(error) }
            guard let self, self.requestID == id else { return }
            self.requestID = nil
            self.task = nil
            guard !Task.isCancelled, isAuthorized() else { return }
            switch result {
            case .success(let chat): onOpen(chat)
            case .failure(let error):
                guard !(error is CancellationError), (error as? NexusError) != .cancelled else { return }
                switch error as? NexusError {
                case .notFound, .forbidden: onFailure(.accessUnavailable)
                default: onFailure(.temporary)
                }
            }
        }
        return task
    }

    func cancel() {
        requestID = nil
        task?.cancel()
        task = nil
    }

    func waitForCurrentOperation() async { await task?.value }
}
