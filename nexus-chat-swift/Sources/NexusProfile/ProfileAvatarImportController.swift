import Foundation
import Observation

/// Owns the photo-picker read until it can hand an upload to the store.
/// Invalidating the generation also rejects loaders that ignore cancellation.
@MainActor
@Observable
final class ProfileAvatarImportController {
    private(set) var isImporting = false
    @ObservationIgnored private var generation: UUID?
    @ObservationIgnored private var task: Task<Void, Never>?

    @discardableResult
    func start(
        load: @escaping @MainActor () async throws -> AvatarUpload,
        commit: @escaping @MainActor (AvatarUpload) -> Void,
        onFailure: @escaping @MainActor (any Error) -> Void,
        onFinish: @escaping @MainActor () -> Void
    ) -> Task<Void, Never> {
        cancel()
        let identifier = UUID()
        generation = identifier
        isImporting = true
        let next = Task { @MainActor [weak self] in
            guard !Task.isCancelled, self?.generation == identifier else { return }
            do {
                let upload = try await load()
                guard !Task.isCancelled, self?.generation == identifier else { return }
                commit(upload)
            } catch is CancellationError {
                // Cancelling a picker read is not an upload failure.
            } catch {
                guard !Task.isCancelled, self?.generation == identifier else { return }
                onFailure(error)
            }
            guard self?.generation == identifier else { return }
            self?.generation = nil
            self?.task = nil
            self?.isImporting = false
            onFinish()
        }
        task = next
        return next
    }

    func cancel() {
        generation = nil
        isImporting = false
        task?.cancel()
        task = nil
    }
}
