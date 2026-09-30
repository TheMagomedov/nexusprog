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

/// Display footprints used to budget inline media decoding.
///
/// These values mirror the existing SwiftUI frames; they do not change layout.
/// Supplying the largest possible rendered size prevents the remote-image
/// pipeline from falling back to its legacy 2048 px decode for small bubbles.
enum ConversationMediaDecodeSizing {
    static let standalonePhotoMaximum = CGSize(width: 290, height: 320)
    static let standaloneSticker = CGSize(width: 184, height: 184)
    static let loopingVideoPosterMaximum = CGSize(width: 290, height: 210)

    static func photoTargetSize(
        kind: MediaKind,
        albumCellSize: CGSize?
    ) -> CGSize {
        if let albumCellSize, isUsable(albumCellSize) {
            return albumCellSize
        }
        return kind == .sticker
            ? standaloneSticker : standalonePhotoMaximum
    }

    static func loopingVideoPosterTargetSize(
        albumCellSize: CGSize?
    ) -> CGSize {
        if let albumCellSize, isUsable(albumCellSize) {
            return albumCellSize
        }
        return loopingVideoPosterMaximum
    }

    private static func isUsable(_ size: CGSize) -> Bool {
        size.width.isFinite && size.height.isFinite
            && size.width > 0 && size.height > 0
    }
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

/// Resolves only the bottom-docked part of the system keyboard. The
/// conversation deliberately keeps its full viewport mounted and moves the
/// bottom chrome by this amount, so the header never participates in the
/// keyboard resize and the reading position remains stable.
enum ConversationKeyboardAvoidancePolicy {
    static let dockedEdgeTolerance: CGFloat = 2

    static func occlusion(
        viewBottom: CGFloat,
        keyboardFrame: CGRect,
        windowBounds: CGRect
    ) -> CGFloat {
        guard viewBottom.isFinite,
              keyboardFrame.minY.isFinite,
              keyboardFrame.maxY.isFinite,
              keyboardFrame.width.isFinite,
              keyboardFrame.height.isFinite,
              windowBounds.minY.isFinite,
              windowBounds.maxY.isFinite,
              keyboardFrame.width > 0,
              keyboardFrame.height > 0,
              keyboardFrame.intersects(windowBounds),
              keyboardFrame.maxY
                >= windowBounds.maxY - dockedEdgeTolerance
        else { return 0 }

        let boundedViewBottom = min(
            windowBounds.maxY,
            max(windowBounds.minY, viewBottom)
        )
        return min(
            windowBounds.height,
            max(0, boundedViewBottom - keyboardFrame.minY)
        )
    }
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

/// View-local bookkeeping for messages that arrive while the reader is away
/// from the bottom of the timeline. Keeping ordered stable identities lets the
/// view render both a numeric jump control and one deterministic unread seam.
struct ConversationUnseenMessagesState: Equatable, Sendable {
    private(set) var messageIDs: [String] = []

    var count: Int { messageIDs.count }
    var firstMessageID: String? { messageIDs.first }
    var isEmpty: Bool { messageIDs.isEmpty }

    mutating func register(
        messageID: String,
        isIncoming: Bool,
        isNearBottom: Bool
    ) {
        guard isIncoming,
              !isNearBottom,
              !messageID.isEmpty,
              !messageIDs.contains(messageID)
        else { return }
        messageIDs.append(messageID)
    }

    mutating func markCaughtUp() {
        messageIDs.removeAll(keepingCapacity: false)
    }

    mutating func reconcile(availableMessageIDs: Set<String>) {
        messageIDs.removeAll { !availableMessageIDs.contains($0) }
    }
}

/// Best local fallback for opening a chat at its unread seam until the backend
/// exposes an authoritative first-unread message ID or read sequence.
///
/// `ChatSummary.unreadCount` counts incoming messages. The initial page can be
/// shorter than that backlog, so every loaded incoming row is treated as
/// unread when the count exceeds the available page instead of silently
/// jumping to the tail and acknowledging unseen history.
struct ConversationInitialUnreadPlan: Equatable, Sendable {
    let targetMessageID: String
    let unreadMessageIDs: [String]

    static func resolve(
        messages: [Message],
        unreadCount: Int
    ) -> ConversationInitialUnreadPlan? {
        guard unreadCount > 0 else { return nil }
        let incoming = messages.filter {
            !$0.isOutgoing
                && $0.messageID != nil
                && $0.deliveryState != .deleted
        }
        guard !incoming.isEmpty else { return nil }
        let count = min(unreadCount, incoming.count)
        let ids = incoming.suffix(count).map(\.id)
        guard let target = ids.first else { return nil }
        return ConversationInitialUnreadPlan(
            targetMessageID: target,
            unreadMessageIDs: ids
        )
    }
}

enum ConversationLiveStatusKind: Equatable, Sendable {
    case regular
    case online
    case typing
    case recordingVoice
}

/// Maps server/localized subtitle copy to a stable visual status without
/// changing the actual accessibility label supplied by the host.
enum ConversationLiveStatusPolicy {
    static func kind(for subtitle: String?) -> ConversationLiveStatusKind {
        guard let subtitle else { return .regular }
        let normalized = subtitle
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !normalized.isEmpty else { return .regular }

        if normalized.contains("печатает")
            || normalized.contains("typing")
        {
            return .typing
        }
        if normalized.contains("записывает")
            || normalized.contains("recording voice")
            || normalized.contains("recording audio")
        {
            return .recordingVoice
        }
        if normalized.contains("онлайн") || normalized.contains("online") {
            return .online
        }
        return .regular
    }
}

struct ConversationSearchTextSegment: Equatable, Sendable {
    let text: String
    let isMatch: Bool
}

/// Splits a search result into display segments so SwiftUI can emphasize every
/// match without injecting markup or losing the original Unicode spelling.
enum ConversationSearchHighlightPolicy {
    static func segments(
        in text: String,
        matching query: String
    ) -> [ConversationSearchTextSegment] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !needle.isEmpty else {
            return text.isEmpty
                ? []
                : [ConversationSearchTextSegment(
                    text: text,
                    isMatch: false
                )]
        }

        var result: [ConversationSearchTextSegment] = []
        var cursor = text.startIndex
        while cursor < text.endIndex,
              let match = text.range(
                  of: needle,
                  options: [.caseInsensitive, .diacriticInsensitive],
                  range: cursor..<text.endIndex
              )
        {
            if cursor < match.lowerBound {
                result.append(ConversationSearchTextSegment(
                    text: String(text[cursor..<match.lowerBound]),
                    isMatch: false
                ))
            }
            result.append(ConversationSearchTextSegment(
                text: String(text[match]),
                isMatch: true
            ))
            cursor = match.upperBound
        }
        if cursor < text.endIndex {
            result.append(ConversationSearchTextSegment(
                text: String(text[cursor..<text.endIndex]),
                isMatch: false
            ))
        }
        return result.isEmpty
            ? [ConversationSearchTextSegment(text: text, isMatch: false)]
            : result
    }
}

struct ConversationMediaDismissPresentation: Equatable, Sendable {
    let offsetY: CGFloat
    let progress: CGFloat
    let scale: CGFloat
    let cornerRadius: CGFloat
    let backdropOpacity: Double
}

/// Interactive pull-down geometry shared by image and video viewers.
///
/// The first part follows the finger, then adds resistance so a long throw does
/// not detach the media from the display. Completion also considers projected
/// travel, making a short fast flick feel as responsive as a deliberate drag.
enum ConversationMediaDismissPolicy {
    static let completionDistance: CGFloat = 118
    static let projectedCompletionDistance: CGFloat = 210
    static let verticalDominance: CGFloat = 1.12
    private static let resistanceStart: CGFloat = 84
    private static let resistance: CGFloat = 0.42

    static func presentation(
        for translation: CGSize,
        containerHeight: CGFloat
    ) -> ConversationMediaDismissPresentation {
        guard let downward = downwardAmount(for: translation) else {
            return identityPresentation
        }
        let height = containerHeight.isFinite
            ? max(1, containerHeight) : 1
        let resisted = downward <= resistanceStart
            ? downward
            : resistanceStart
                + (downward - resistanceStart) * resistance
        let maximumOffset = min(310, height * 0.42)
        let offset = min(maximumOffset, resisted)
        let progress = min(1, offset / max(150, height * 0.26))

        return ConversationMediaDismissPresentation(
            offsetY: offset,
            progress: progress,
            scale: 1 - progress * 0.075,
            cornerRadius: progress * 28,
            backdropOpacity: 1 - Double(progress) * 0.58
        )
    }

    static func shouldDismiss(
        translation: CGSize,
        predictedEndTranslation: CGSize
    ) -> Bool {
        guard let downward = downwardAmount(for: translation) else {
            return false
        }
        let projected = downwardAmount(for: predictedEndTranslation) ?? 0
        return downward >= completionDistance
            || projected >= projectedCompletionDistance
    }

    private static var identityPresentation:
        ConversationMediaDismissPresentation
    {
        ConversationMediaDismissPresentation(
            offsetY: 0,
            progress: 0,
            scale: 1,
            cornerRadius: 0,
            backdropOpacity: 1
        )
    }

    private static func downwardAmount(
        for translation: CGSize
    ) -> CGFloat? {
        guard translation.width.isFinite,
              translation.height.isFinite,
              translation.height > 0,
              translation.height
                > abs(translation.width) * verticalDominance
        else { return nil }
        return translation.height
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
    static let maximumInteractiveOffset: CGFloat = 124
    static let postThresholdResistance: CGFloat = 0.24

    static func interactiveOffset(
        startLocation: CGPoint,
        translation: CGSize,
        isEnabled: Bool
    ) -> CGFloat {
        guard isEnabled,
              startLocation.x.isFinite,
              startLocation.x >= systemEdgeExclusion,
              translation.width.isFinite,
              translation.height.isFinite,
              translation.width > 0,
              translation.width
                > abs(translation.height) * horizontalDominance
        else { return 0 }

        guard translation.width > completionDistance else {
            return translation.width
        }
        let resisted = completionDistance
            + (translation.width - completionDistance)
                * postThresholdResistance
        return min(maximumInteractiveOffset, resisted)
    }

    static func hasCrossedThreshold(
        interactiveOffset: CGFloat
    ) -> Bool {
        interactiveOffset.isFinite
            && interactiveOffset >= completionDistance
    }

    static func progress(interactiveOffset: CGFloat) -> CGFloat {
        guard interactiveOffset.isFinite else { return 0 }
        return min(1, max(0, interactiveOffset / completionDistance))
    }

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
        // Every attachment remains a real, tappable grid cell. The bounded
        // upper limit prevents an unusually large backend payload from
        // becoming one enormous bubble while covering normal messenger albums.
        guard (2...10).contains(attachments.count) else { return false }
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
        case 4...10:
            compactRows(for: attachmentCount)
        default:
            []
        }
    }

    private static func compactRows(for attachmentCount: Int) -> [[Int]] {
        guard attachmentCount >= 4 else { return [] }
        var result: [[Int]] = []
        var index = 0
        if !attachmentCount.isMultiple(of: 2) {
            result.append([0])
            index = 1
        }
        while index < attachmentCount {
            result.append(
                Array(index..<min(attachmentCount, index + 2))
            )
            index += 2
        }
        return result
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
