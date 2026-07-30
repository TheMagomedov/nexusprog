import Foundation
import NexusDomain

/// Semantic events are resolved before reaching UIKit so interaction surfaces
/// can share the same feedback and the choice remains unit-testable.
enum MessageInteractionHapticEvent: Equatable, Sendable {
    case reactionAdded
    case reactionRemoved
    case contextOpened
    case retryRequested
    case navigation
    case dismissThreshold
    case messageSent
    case replyTriggered
}

enum MessageInteractionHapticPolicy {
    static func reactionToggle(
        for reaction: MessageReaction
    ) -> MessageInteractionHapticEvent {
        reaction.isMine ? .reactionRemoved : .reactionAdded
    }
}

/// Stable, typed actions rendered by the Figma message context menu.
///
/// Sources: `6967:23320` (recipient) and `6967:23898` (sender).
public enum NexusMessageContextAction: String, CaseIterable, Identifiable,
    Sendable
{
    case reply
    case copy
    case edit
    case pin
    case forward
    case delete
    case select

    public var id: String { rawValue }
}

public struct NexusMessageContextCapabilities: Equatable, Sendable {
    public let canReply: Bool
    public let canCopy: Bool
    public let canEdit: Bool
    public let canPin: Bool
    public let canForward: Bool
    public let canDelete: Bool
    public let canSelect: Bool

    public init(
        canReply: Bool,
        canCopy: Bool,
        canEdit: Bool,
        canPin: Bool,
        canForward: Bool,
        canDelete: Bool,
        canSelect: Bool
    ) {
        self.canReply = canReply
        self.canCopy = canCopy
        self.canEdit = canEdit
        self.canPin = canPin
        self.canForward = canForward
        self.canDelete = canDelete
        self.canSelect = canSelect
    }

    /// Figma order is intentionally centralized so incoming and outgoing
    /// menus cannot silently drift apart as capabilities change.
    public var orderedActions: [NexusMessageContextAction] {
        var values: [NexusMessageContextAction] = []
        if canReply { values.append(.reply) }
        if canCopy { values.append(.copy) }
        if canEdit { values.append(.edit) }
        if canPin { values.append(.pin) }
        if canForward { values.append(.forward) }
        if canDelete { values.append(.delete) }
        if canSelect { values.append(.select) }
        return values
    }
}

/// View-local multi-selection state. It stores immutable client message IDs,
/// never array offsets or server IDs that can appear after acknowledgement.
public struct NexusMessageSelectionState: Equatable, Sendable {
    public private(set) var selectedIDs: Set<ClientMessageID>
    public private(set) var isActive: Bool

    public init(
        selectedIDs: Set<ClientMessageID> = [],
        isActive: Bool = false
    ) {
        self.selectedIDs = selectedIDs
        self.isActive = isActive
    }

    public var count: Int { selectedIDs.count }

    public func contains(_ message: Message) -> Bool {
        selectedIDs.contains(message.clientMessageID)
    }

    public mutating func begin(with message: Message) {
        isActive = true
        selectedIDs = [message.clientMessageID]
    }

    public mutating func toggle(_ message: Message) {
        guard isActive else {
            begin(with: message)
            return
        }
        if !selectedIDs.insert(message.clientMessageID).inserted {
            selectedIDs.remove(message.clientMessageID)
        }
    }

    public mutating func cancel() {
        isActive = false
        selectedIDs.removeAll(keepingCapacity: false)
    }

    /// Removes identities that disappeared after realtime delete/refresh.
    /// Selection mode intentionally remains active with zero items until the
    /// user cancels, matching native edit-mode behavior.
    public mutating func reconcile(with messages: [Message]) {
        let available = Set(messages.map(\.clientMessageID))
        selectedIDs.formIntersection(available)
    }

    public func messages(from messages: [Message]) -> [Message] {
        messages.filter { selectedIDs.contains($0.clientMessageID) }
    }
}

public struct NexusMediaViewerPolicy: Equatable, Sendable {
    public let canOpen: Bool
    public let canShare: Bool
    public let canSaveToPhotos: Bool

    public init(
        canOpen: Bool,
        canShare: Bool,
        canSaveToPhotos: Bool
    ) {
        self.canOpen = canOpen
        self.canShare = canShare
        self.canSaveToPhotos = canSaveToPhotos
    }

    public static func ordinary(
        attachment: MediaAttachment
    ) -> NexusMediaViewerPolicy {
        guard !attachment.isProtected, !attachment.isViewOnce else {
            return NexusMediaViewerPolicy(
                canOpen: false,
                canShare: false,
                canSaveToPhotos: false
            )
        }
        let supported = attachment.kind == .photo
            || attachment.kind == .video
            || attachment.kind == .gif
        return NexusMediaViewerPolicy(
            canOpen: supported,
            canShare: supported,
            canSaveToPhotos: attachment.kind == .photo
                || attachment.kind == .video
        )
    }
}
