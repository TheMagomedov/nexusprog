import Foundation
import NexusDomain

enum ConversationUnavailableContentKind: Equatable, Sendable {
    case media
    case audio
    case message
}

enum ConversationDeliveryIndicatorKind: Equatable, Sendable {
    case pending
    case submitting
    case accepted
    case delivered
    case read
    case retry
    case hidden
}

struct ConversationDeliveryIndicator: Equatable, Sendable {
    let kind: ConversationDeliveryIndicatorKind
    let checkmarkCount: Int
    let isReadTinted: Bool
    let isRetryInteractive: Bool
}

/// Geometry for the standalone circular video-note renderer.
///
/// `leadingOffset` is resolved here instead of in the SwiftUI view so incoming
/// and outgoing notes use the same deterministic 8-point edge alignment. On a
/// narrow host the circle is clamped to the available width and never escapes
/// the timeline's bounds.
struct ConversationCircularVideoNoteLayout: Equatable, Sendable {
    let diameter: CGFloat
    let edgeInset: CGFloat
    let leadingOffset: CGFloat
}

/// Clear space kept at the beginning and end of the timeline while the actual
/// scroll viewport continues below the floating conversation chrome.
struct ConversationTimelineClearance: Equatable, Sendable {
    let top: CGFloat
    let bottom: CGFloat
    let scrollsUnderChrome: Bool
}

enum ConversationChromeLayer: Equatable, Sendable {
    case primary
    case emoji
}

enum ConversationChromeBackgroundStyle: Equatable, Sendable {
    case transparent
    case bounded
}

/// The header and write bar are independent glass controls and therefore do
/// not get an enclosing tray. Emoji content is a real panel, so its background
/// remains bounded to the panel's own geometry.
struct ConversationChromePolicy: Equatable, Sendable {
    let backgroundStyle: ConversationChromeBackgroundStyle
    let isBounded: Bool
}

enum ConversationPresentation {
    private static let videoNoteReferenceDiameter: CGFloat = 220
    private static let videoNoteReferenceEdgeInset: CGFloat = 8

    static func messagesBelongToSameGroup(
        _ lhs: Message,
        _ rhs: Message,
        calendar: Calendar = .current
    ) -> Bool {
        lhs.senderID == rhs.senderID
            && lhs.isOutgoing == rhs.isOutgoing
            && calendar.isDate(lhs.createdAt, inSameDayAs: rhs.createdAt)
            && abs(rhs.createdAt.timeIntervalSince(lhs.createdAt)) < 300
    }

    static func unavailableContentKind(
        for rawType: String
    ) -> ConversationUnavailableContentKind {
        switch rawType.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        {
        case "media", "image", "photo", "video":
            .media
        case "audio", "voice":
            .audio
        default:
            .message
        }
    }

    /// Photo/GIF albums use the compact two-column renderer from the Figma
    /// message matrix. Other attachment combinations keep their dedicated
    /// renderer so audio playback, documents and video-note geometry are not
    /// accidentally compressed into a gallery cell.
    static func usesCompactMediaGrid(
        _ attachments: [MediaAttachment]
    ) -> Bool {
        guard (2...4).contains(attachments.count) else { return false }
        return attachments.allSatisfy { attachment in
            !attachment.isProtected
                && !attachment.isViewOnce
                && [.photo, .gif].contains(attachment.kind)
        }
    }

    /// Telegram-style albums preserve the visual reading order from the
    /// reference matrix: a three-item album has one wide leading image and a
    /// two-up row beneath it. Returning stable source indexes keeps the view
    /// deterministic without copying or inventing media.
    static func compactMediaGridRows(
        attachmentCount: Int
    ) -> [[Int]] {
        switch attachmentCount {
        case 2:
            [[0, 1]]
        case 3:
            [[0], [1, 2]]
        case 4:
            [[0, 1], [2, 3]]
        default:
            []
        }
    }

    /// Returns the only attachment that may bypass the ordinary message
    /// bubble and render as a standalone circular video note.
    ///
    /// Protected/view-once media deliberately fails closed because its lease,
    /// privacy and unavailable states must remain in the normal message
    /// container. Captions, albums and mixed attachment sets also keep the
    /// bubble renderer so no content is visually detached from its message.
    static func standaloneCircularVideoNote(
        in content: MessageContent
    ) -> MediaAttachment? {
        guard case let .media(caption, attachments) = content,
              caption?.trimmingCharacters(in: .whitespacesAndNewlines)
                .isEmpty != false,
              attachments.count == 1,
              let attachment = attachments.first,
              attachment.kind == .videoNote,
              !attachment.isProtected,
              !attachment.isViewOnce
        else { return nil }
        return attachment
    }

    /// A single ordinary sticker is artwork rather than a rectangular card.
    /// Protected/view-once payloads and captions stay in the regular bubble so
    /// their security state and text cannot become visually detached.
    static func standaloneSticker(
        in content: MessageContent
    ) -> MediaAttachment? {
        guard case let .media(caption, attachments) = content,
              caption?.trimmingCharacters(in: .whitespacesAndNewlines)
                .isEmpty != false,
              attachments.count == 1,
              let attachment = attachments.first,
              attachment.kind == .sticker,
              !attachment.isProtected,
              !attachment.isViewOnce
        else { return nil }
        return attachment
    }

    static func deliveryIndicator(
        for state: MessageDeliveryState
    ) -> ConversationDeliveryIndicator {
        switch state {
        case .preparing, .queued:
            ConversationDeliveryIndicator(
                kind: .pending,
                checkmarkCount: 0,
                isReadTinted: false,
                isRetryInteractive: false
            )
        case .submitting:
            ConversationDeliveryIndicator(
                kind: .submitting,
                checkmarkCount: 0,
                isReadTinted: false,
                isRetryInteractive: false
            )
        case .accepted:
            ConversationDeliveryIndicator(
                kind: .accepted,
                checkmarkCount: 1,
                isReadTinted: false,
                isRetryInteractive: false
            )
        case .delivered:
            ConversationDeliveryIndicator(
                kind: .delivered,
                checkmarkCount: 2,
                isReadTinted: false,
                isRetryInteractive: false
            )
        case .read:
            ConversationDeliveryIndicator(
                kind: .read,
                checkmarkCount: 2,
                isReadTinted: true,
                isRetryInteractive: false
            )
        case .failed:
            ConversationDeliveryIndicator(
                kind: .retry,
                checkmarkCount: 0,
                isReadTinted: false,
                isRetryInteractive: true
            )
        case .deleted:
            ConversationDeliveryIndicator(
                kind: .hidden,
                checkmarkCount: 0,
                isReadTinted: false,
                isRetryInteractive: false
            )
        }
    }

    /// Figma video-note frames use a 220-point circle inside a 402-point
    /// timeline with an 8-point edge inset. The reference diameter is retained
    /// on regular phones and shrinks only when a narrow container cannot fit it.
    static func circularVideoNoteLayout(
        containerWidth: CGFloat,
        isOutgoing: Bool
    ) -> ConversationCircularVideoNoteLayout {
        let width = containerWidth.isFinite ? max(0, containerWidth) : 0
        let edgeInset = min(
            videoNoteReferenceEdgeInset,
            width / 2
        )
        let diameter = min(
            videoNoteReferenceDiameter,
            max(0, width - (edgeInset * 2))
        )
        let incomingOffset = edgeInset
        let outgoingOffset = max(
            edgeInset,
            width - edgeInset - diameter
        )

        return ConversationCircularVideoNoteLayout(
            diameter: diameter,
            edgeInset: edgeInset,
            leadingOffset: isOutgoing ? outgoingOffset : incomingOffset
        )
    }

    /// Composes every visible top and bottom chrome layer into rest-position
    /// clearances without reducing the actual timeline viewport. Invalid and
    /// negative measurements are ignored so transient layout measurements can
    /// never push content outside the scrollable region.
    static func timelineClearance(
        topComponents: [CGFloat],
        bottomComponents: [CGFloat]
    ) -> ConversationTimelineClearance {
        ConversationTimelineClearance(
            top: composedClearance(topComponents),
            bottom: composedClearance(bottomComponents),
            scrollsUnderChrome: true
        )
    }

    static func chromePolicy(
        for layer: ConversationChromeLayer
    ) -> ConversationChromePolicy {
        switch layer {
        case .primary:
            ConversationChromePolicy(
                backgroundStyle: .transparent,
                isBounded: false
            )
        case .emoji:
            ConversationChromePolicy(
                backgroundStyle: .bounded,
                isBounded: true
            )
        }
    }

    private static func composedClearance(
        _ components: [CGFloat]
    ) -> CGFloat {
        components.reduce(into: 0) { result, component in
            guard component.isFinite, component > 0 else { return }
            result += component
        }
    }
}
