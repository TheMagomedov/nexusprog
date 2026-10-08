import Foundation
import Observation

/// Imports an editor's temporary output without consuming the original
/// composer draft. Only the currently presented session may claim the copy.
@MainActor @Observable
final class AttachmentEditPreparation {
    typealias Stage = @Sendable (URL, MessagingFileAttachmentKind) async throws -> PendingFileAttachment
    private(set) var isPreparing = false
    private(set) var error: (any Error)?
    @ObservationIgnored private var requestID = UUID()
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let stage: Stage

    init(stage: @escaping Stage = { url, kind in
        let operation = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            if kind == .document { return try AttachmentDraftStager.stageDocument(from: url) }
            return try AttachmentDraftStager.stageMedia(from: url, kind: kind)
        }
        return try await withTaskCancellationHandler { try await operation.value }
            onCancel: { operation.cancel() }
    }) {
        self.stage = stage
    }

    func prepare(from url: URL, kind: MessagingFileAttachmentKind,
                 claim: @escaping @MainActor (PendingFileAttachment) -> Void) {
        let stage = stage
        prepare(operation: { try await stage(url, kind) }, claim: claim)
    }

    func prepare(operation: @escaping @Sendable () async throws -> PendingFileAttachment,
                 claim: @escaping @MainActor (PendingFileAttachment) -> Void) {
        cancel()
        let request = UUID()
        requestID = request
        isPreparing = true
        error = nil
        task = Task { [weak self] in
            do {
                let draft = try await operation()
                guard !Task.isCancelled, let self, self.requestID == request else {
                    AttachmentDraftStager.discard(draft)
                    return
                }
                self.task = nil
                self.isPreparing = false
                claim(draft)
            } catch {
                guard !Task.isCancelled, let self, self.requestID == request else { return }
                self.task = nil
                self.isPreparing = false
                self.error = error
            }
        }
    }

    func cancel() {
        requestID = UUID()
        task?.cancel()
        task = nil
        isPreparing = false
    }

    deinit { task?.cancel() }
}
