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

/// Stable geometry policy for the multiline composer.
///
/// A flexible `maxHeight` expands to the parent's proposal even when the
/// TextField is empty. Resolving an exact, bounded height from a small visual
/// line bucket keeps the idle composer compact and lets the timeline reserve
/// precisely the same amount of space.
struct ConversationComposerLayoutPolicy: Equatable, Sendable {
    static let estimatedUnicodeScalarsPerLine = 30

    static func visualLineCount(
        for draft: String,
        maximumLines: Int
    ) -> Int {
        let safeMaximum = max(1, maximumLines)
        let logicalLines = draft.split(
            separator: "\n",
            omittingEmptySubsequences: false
        )
        let estimatedLines = logicalLines.reduce(into: 0) { result, line in
            let scalarCount = max(1, line.unicodeScalars.count)
            result += max(
                1,
                Int(ceil(
                    Double(scalarCount)
                        / Double(estimatedUnicodeScalarsPerLine)
                ))
            )
        }
        return min(safeMaximum, max(1, estimatedLines))
    }

    static func fieldHeight(
        visualLineCount: Int,
        compactHeight: CGFloat,
        lineStep: CGFloat,
        maximumHeight: CGFloat
    ) -> CGFloat {
        let compact = compactHeight.isFinite ? max(1, compactHeight) : 1
        let maximum = maximumHeight.isFinite
            ? max(compact, maximumHeight) : compact
        let step = lineStep.isFinite ? max(0, lineStep) : 0
        let lines = max(1, visualLineCount)
        return min(maximum, compact + CGFloat(lines - 1) * step)
    }
}

/// Physical swipe policy shared by every message bubble.
///
/// Reply is deliberately trailing-to-leading on the shipped left-to-right
/// interface, regardless of message ownership. This keeps the opposite
/// leading-to-trailing direction exclusively available for chat navigation.
struct ConversationSwipeToReplyPolicy: Equatable, Sendable {
    static let minimumDragDistance: CGFloat = 18
    static let triggerDistance: CGFloat = 54
    static let maximumOffset: CGFloat = 72
    static let horizontalDominance: CGFloat = 1.25

    static func dragOffset(
        for translation: CGSize,
        isEnabled: Bool
    ) -> CGFloat {
        guard isEnabled,
              let amount = leftwardAmount(for: translation)
        else { return 0 }
        return -min(maximumOffset, amount)
    }

    static func shouldReply(
        for translation: CGSize,
        isEnabled: Bool
    ) -> Bool {
        guard isEnabled,
              let amount = leftwardAmount(for: translation)
        else { return false }
        return amount >= triggerDistance
    }

    private static func leftwardAmount(
        for translation: CGSize
    ) -> CGFloat? {
        guard translation.width.isFinite,
              translation.height.isFinite,
              translation.width < 0,
              abs(translation.width)
                > abs(translation.height) * horizontalDominance
        else { return nil }
        return -translation.width
    }
}

/// Wide-area fallback for a conversation's leading-to-trailing back gesture.
///
/// The system edge recognizer keeps ownership of the first few points. A
/// horizontal drag that starts inside the timeline can also dismiss the chat,
/// while vertical scrolling and the opposite reply direction remain untouched.
struct ConversationWideAreaBackGesturePolicy: Equatable, Sendable {
    static let minimumDragDistance: CGFloat = 22
    static let systemEdgeExclusion: CGFloat = 24
    static let completionDistance: CGFloat = 88
    static let projectedCompletionDistance: CGFloat = 132
    static let horizontalDominance: CGFloat = 1.25

    static func shouldDismiss(
        startLocation: CGPoint,
        translation: CGSize,
        predictedEndTranslation: CGSize,
        isEnabled: Bool
    ) -> Bool {
        guard isEnabled,
              startLocation.x.isFinite,
              startLocation.x >= systemEdgeExclusion,
              translation.width.isFinite,
              translation.height.isFinite,
              predictedEndTranslation.width.isFinite,
              translation.width > 0,
              translation.width
                > abs(translation.height) * horizontalDominance
        else { return false }

        return translation.width >= completionDistance
            || predictedEndTranslation.width >= projectedCompletionDistance
    }
}

enum ConversationPresentation {
    private static let videoNoteReferenceDiameter: CGFloat = 200
    private static let videoNoteReferenceEdgeInset: CGFloat = 8

    static func messagesBelongToSameGroup(
        _ lhs: Message,
        _ rhs: Message,
        calendar: Calendar = .current
    ) -> Bool {
        ConversationMessageGrouping(calendar: calendar).canGroup(lhs, rhs)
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

    /// Photo/GIF albums use the compact two-column renderer from the message
    /// matrix. Other attachment combinations keep their dedicated renderer so
    /// audio playback, documents and video-note geometry are not accidentally
    /// compressed into a gallery cell.
    static func usesCompactMediaGrid(
        _ attachments: [MediaAttachment]
    ) -> Bool {
        // The compact renderer intentionally exposes at most four cells.
        // Larger albums stay in the ordinary list until the product has a
        // real album viewer; a visual "+N" overlay alone would make those
        // hidden attachments impossible to open.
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

    /// Circular video notes keep a compact 200-point silhouette inside a
    /// regular phone timeline with an 8-point edge inset. The diameter shrinks
    /// only when a narrow container cannot fit it.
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
