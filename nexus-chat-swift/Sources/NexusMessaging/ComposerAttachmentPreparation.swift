import Foundation

/// Preparation ends only after the repository has committed the local outbox
/// entry. Network delivery is independent and remains retryable in the store.
enum AttachmentPreparationOutcome: Equatable {
    case enqueued
    case failed
    case cancelled
}

/// Explicitly transfers ownership back to a still-visible composer on failure.
/// Cancellation never permits reclaiming a file, including after revocation.
enum AttachmentPreparationDisposition: Equatable {
    case finishComposer
    case retainDraft
    case discardDraft
}

/// The store leases the selected file during preparation. Removing/replacing
/// the preview must not delete that file while repository work still uses it.
struct ComposerAttachmentPreparation {
    private(set) var attachmentID: UUID?
    private var originalSelectionDismissed = false

    mutating func begin(_ id: UUID) -> Bool {
        guard attachmentID == nil else { return false }
        attachmentID = id
        originalSelectionDismissed = false
        return true
    }

    func owns(_ id: UUID) -> Bool { attachmentID == id }

    mutating func selectionRemoved(_ id: UUID, conversationClosed: Bool) {
        originalSelectionDismissed = owns(id) && conversationClosed
    }

    mutating func selectionReplaced() {
        originalSelectionDismissed = false
    }

    mutating func resolve(
        _ outcome: AttachmentPreparationOutcome,
        attachmentID id: UUID,
        currentAttachmentID: UUID?,
        isPresented: Bool
    ) -> AttachmentPreparationDisposition {
        guard attachmentID == id else { return .discardDraft }
        attachmentID = nil
        let finishesDismissedCaption = originalSelectionDismissed
            && currentAttachmentID == nil
        originalSelectionDismissed = false
        // Closing the chat saves its caption. Reconcile that same caption on
        // later success too; the store still checks its draft revision. A new
        // selection or explicit removal does not grant this acknowledgement.
        if outcome == .enqueued, finishesDismissedCaption {
            return .finishComposer
        }
        guard isPresented, currentAttachmentID == id else {
            return .discardDraft
        }
        switch outcome {
        case .enqueued: return .finishComposer
        case .failed: return .retainDraft
        case .cancelled: return .discardDraft
        }
    }
}
