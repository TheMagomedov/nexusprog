import SwiftUI

/// Semantic colors used by message content.
///
/// Resolve the palette once at the message-list boundary with the current
/// `colorScheme` and `colorSchemeContrast`, then pass it to message views.
/// Keeping environment reads out of individual content views avoids a second
/// theme implementation for every message type.
public struct NexusMessagePalette: Sendable {
    public let incomingBubble: Color
    public let outgoingBubble: Color
    public let incomingReplyBackground: Color
    public let outgoingReplyBackground: Color
    public let incomingText: Color
    public let outgoingText: Color
    public let secondaryText: Color
    public let metadataText: Color
    public let accent: Color
    public let replyAccent: Color
    public let reactionBackground: Color
    public let reactionSelectedBackground: Color
    public let separatorBackground: Color

    public init(
        incomingBubble: Color,
        outgoingBubble: Color,
        incomingReplyBackground: Color,
        outgoingReplyBackground: Color,
        incomingText: Color,
        outgoingText: Color,
        secondaryText: Color,
        metadataText: Color,
        accent: Color,
        replyAccent: Color,
        reactionBackground: Color,
        reactionSelectedBackground: Color,
        separatorBackground: Color
    ) {
        self.incomingBubble = incomingBubble
        self.outgoingBubble = outgoingBubble
        self.incomingReplyBackground = incomingReplyBackground
        self.outgoingReplyBackground = outgoingReplyBackground
        self.incomingText = incomingText
        self.outgoingText = outgoingText
        self.secondaryText = secondaryText
        self.metadataText = metadataText
        self.accent = accent
        self.replyAccent = replyAccent
        self.reactionBackground = reactionBackground
        self.reactionSelectedBackground = reactionSelectedBackground
        self.separatorBackground = separatorBackground
    }

    public static func resolved(
        colorScheme: ColorScheme,
        contrast: ColorSchemeContrast
    ) -> Self {
        switch (colorScheme, contrast) {
        case (.dark, .increased):
            darkIncreasedContrast
        case (.dark, _):
            dark
        case (_, .increased):
            lightIncreasedContrast
        default:
            light
        }
    }

    public func bubble(
        for direction: NexusMessageBubbleDirection
    ) -> Color {
        direction == .outgoing ? outgoingBubble : incomingBubble
    }

    public func primaryText(
        for direction: NexusMessageBubbleDirection
    ) -> Color {
        direction == .outgoing ? outgoingText : incomingText
    }

    public func replyBackground(
        for direction: NexusMessageBubbleDirection
    ) -> Color {
        direction == .outgoing
            ? outgoingReplyBackground : incomingReplyBackground
    }

    private static let light = Self(
        incomingBubble: Color(red: 1, green: 1, blue: 1),
        outgoingBubble: Color(
            red: 217 / 255,
            green: 253 / 255,
            blue: 211 / 255
        ),
        incomingReplyBackground: Color(
            red: 242 / 255,
            green: 243 / 255,
            blue: 244 / 255
        ),
        outgoingReplyBackground: Color(
            red: 199 / 255,
            green: 237 / 255,
            blue: 190 / 255
        ),
        incomingText: Color(
            red: 19 / 255,
            green: 21 / 255,
            blue: 26 / 255
        ),
        outgoingText: Color(
            red: 20 / 255,
            green: 33 / 255,
            blue: 14 / 255
        ),
        secondaryText: Color(
            red: 92 / 255,
            green: 98 / 255,
            blue: 106 / 255
        ),
        metadataText: Color(
            red: 99 / 255,
            green: 108 / 255,
            blue: 116 / 255
        ),
        accent: NexusColor.electricBlue,
        replyAccent: Color(
            red: 24 / 255,
            green: 137 / 255,
            blue: 242 / 255
        ),
        reactionBackground: Color(
            red: 239 / 255,
            green: 242 / 255,
            blue: 245 / 255
        ),
        reactionSelectedBackground: Color(
            red: 215 / 255,
            green: 238 / 255,
            blue: 1
        ),
        separatorBackground: Color.black.opacity(0.10)
    )

    private static let lightIncreasedContrast = Self(
        incomingBubble: Color(red: 1, green: 1, blue: 1),
        outgoingBubble: Color(
            red: 214 / 255,
            green: 244 / 255,
            blue: 206 / 255
        ),
        incomingReplyBackground: Color(
            red: 230 / 255,
            green: 232 / 255,
            blue: 234 / 255
        ),
        outgoingReplyBackground: Color(
            red: 187 / 255,
            green: 227 / 255,
            blue: 177 / 255
        ),
        incomingText: Color.black,
        outgoingText: Color.black,
        secondaryText: Color(
            red: 56 / 255,
            green: 60 / 255,
            blue: 66 / 255
        ),
        metadataText: Color(
            red: 65 / 255,
            green: 72 / 255,
            blue: 77 / 255
        ),
        accent: Color(
            red: 0,
            green: 103 / 255,
            blue: 217 / 255
        ),
        replyAccent: Color(
            red: 0,
            green: 103 / 255,
            blue: 217 / 255
        ),
        reactionBackground: Color(
            red: 226 / 255,
            green: 230 / 255,
            blue: 233 / 255
        ),
        reactionSelectedBackground: Color(
            red: 185 / 255,
            green: 225 / 255,
            blue: 1
        ),
        separatorBackground: Color.black.opacity(0.24)
    )

    private static let dark = Self(
        incomingBubble: Color(
            red: 35 / 255,
            green: 36 / 255,
            blue: 38 / 255
        ),
        outgoingBubble: Color(
            red: 23 / 255,
            green: 91 / 255,
            blue: 69 / 255
        ),
        incomingReplyBackground: Color(
            red: 28 / 255,
            green: 29 / 255,
            blue: 31 / 255
        ),
        outgoingReplyBackground: Color(
            red: 16 / 255,
            green: 75 / 255,
            blue: 56 / 255
        ),
        incomingText: Color(
            red: 247 / 255,
            green: 247 / 255,
            blue: 250 / 255
        ),
        outgoingText: Color(
            red: 247 / 255,
            green: 250 / 255,
            blue: 248 / 255
        ),
        secondaryText: Color.white.opacity(0.58),
        metadataText: Color.white.opacity(0.58),
        accent: Color(
            red: 88 / 255,
            green: 200 / 255,
            blue: 244 / 255
        ),
        replyAccent: Color(
            red: 88 / 255,
            green: 200 / 255,
            blue: 244 / 255
        ),
        reactionBackground: Color(
            red: 44 / 255,
            green: 45 / 255,
            blue: 47 / 255
        ),
        reactionSelectedBackground: Color(
            red: 52 / 255,
            green: 54 / 255,
            blue: 56 / 255
        ),
        separatorBackground: Color.white.opacity(0.10)
    )

    private static let darkIncreasedContrast = Self(
        incomingBubble: Color(
            red: 57 / 255,
            green: 51 / 255,
            blue: 65 / 255
        ),
        outgoingBubble: Color(
            red: 28 / 255,
            green: 88 / 255,
            blue: 70 / 255
        ),
        incomingReplyBackground: Color(
            red: 20 / 255,
            green: 21 / 255,
            blue: 23 / 255
        ),
        outgoingReplyBackground: Color(
            red: 12 / 255,
            green: 67 / 255,
            blue: 49 / 255
        ),
        incomingText: Color.white,
        outgoingText: Color.white,
        secondaryText: Color.white.opacity(0.86),
        metadataText: Color.white.opacity(0.82),
        accent: Color(
            red: 113 / 255,
            green: 206 / 255,
            blue: 1
        ),
        replyAccent: Color(
            red: 124 / 255,
            green: 227 / 255,
            blue: 1
        ),
        reactionBackground: Color(
            red: 81 / 255,
            green: 74 / 255,
            blue: 91 / 255
        ),
        reactionSelectedBackground: Color(
            red: 15 / 255,
            green: 102 / 255,
            blue: 143 / 255
        ),
        separatorBackground: Color.white.opacity(0.32)
    )
}

/// Compact geometry shared by every message content renderer.
public enum NexusMessageMetrics {
    public static let maximumWidthFraction: CGFloat = 0.82
    public static let maximumBubbleWidth: CGFloat = 320
    public static let screenEdgeInset: CGFloat = 3
    public static let avatarDiameter: CGFloat = 36
    public static let avatarBubbleSpacing: CGFloat = 6

    public static let contentHorizontalPadding: CGFloat = 11
    public static let contentVerticalPadding: CGFloat = 6
    public static let metadataSpacing: CGFloat = 6

    public static let cornerRadius: CGFloat = 16
    public static let connectedCornerRadius: CGFloat = 8
    public static let tailWidth: CGFloat = 6
    public static let tailHeight: CGFloat = 10

    public static let sameGroupSpacing: CGFloat = 0
    public static let differentGroupSpacing: CGFloat = 2 + 1 / 3

    public static let replyBarWidth: CGFloat = 3
    public static let replyThumbnailSize: CGFloat = 32
    public static let reactionHeight: CGFloat = 26
    public static let reactionSpacing: CGFloat = 4
    public static let voiceControlSize: CGFloat = 40
    public static let waveformHeight: CGFloat = 30

    /// Caps wide bubbles while preserving the 82% width relationship on
    /// compact phones. For a 390 pt container the result is 319.8 pt.
    public static func maximumBubbleWidth(
        in containerWidth: CGFloat
    ) -> CGFloat {
        guard containerWidth.isFinite, containerWidth > 0 else { return 0 }
        return min(
            maximumBubbleWidth,
            containerWidth * maximumWidthFraction
        )
    }
}

/// Semantic message ownership. Incoming content occupies the leading edge;
/// outgoing content occupies the trailing edge.
public enum NexusMessageBubbleDirection:
    String,
    CaseIterable,
    Hashable,
    Sendable
{
    case incoming
    case outgoing

    public var semanticEdge: HorizontalEdge {
        self == .incoming ? .leading : .trailing
    }

    public func resolvedSide(
        in layoutDirection: LayoutDirection
    ) -> NexusMessageBubbleSide {
        switch (self, layoutDirection) {
        case (.incoming, .leftToRight), (.outgoing, .rightToLeft):
            .left
        default:
            .right
        }
    }
}

/// Physical edge used only by the shape renderer after resolving RTL.
public enum NexusMessageBubbleSide: Hashable, Sendable {
    case left
    case right
}

/// Position of a visual message inside a consecutive sender run.
public enum NexusMessageGroupPosition:
    String,
    CaseIterable,
    Hashable,
    Sendable
{
    case single
    case first
    case middle
    case last

    public init(beginsGroup: Bool, endsGroup: Bool) {
        switch (beginsGroup, endsGroup) {
        case (true, true):
            self = .single
        case (true, false):
            self = .first
        case (false, false):
            self = .middle
        case (false, true):
            self = .last
        }
    }

    public var showsTail: Bool {
        self == .single || self == .last
    }

    public var beginsGroup: Bool {
        self == .single || self == .first
    }

    public var endsGroup: Bool {
        self == .single || self == .last
    }

    public var joinsPrevious: Bool {
        self == .middle || self == .last
    }

    public var joinsNext: Bool {
        self == .first || self == .middle
    }
}

/// Compact message outline with an integrated 8 x 10 pt tail.
///
/// `Shape` cannot read SwiftUI environment values. Pass
/// `@Environment(\.layoutDirection)` into `layoutDirection` so incoming and
/// outgoing remain leading/trailing aligned in RTL locales.
public struct NexusMessageBubbleShape: InsettableShape {
    public let direction: NexusMessageBubbleDirection
    public let groupPosition: NexusMessageGroupPosition
    public let layoutDirection: LayoutDirection
    public let cornerRadius: CGFloat
    public let connectedCornerRadius: CGFloat

    private var insetAmount: CGFloat = 0

    public init(
        direction: NexusMessageBubbleDirection,
        groupPosition: NexusMessageGroupPosition = .single,
        layoutDirection: LayoutDirection = .leftToRight,
        cornerRadius: CGFloat = NexusMessageMetrics.cornerRadius,
        connectedCornerRadius: CGFloat =
            NexusMessageMetrics.connectedCornerRadius
    ) {
        self.direction = direction
        self.groupPosition = groupPosition
        self.layoutDirection = layoutDirection
        self.cornerRadius = max(0, cornerRadius)
        self.connectedCornerRadius = max(0, connectedCornerRadius)
    }

    /// Compatibility initializer for message rows that already calculate
    /// group boundaries as booleans.
    public init(
        isOutgoing: Bool,
        beginsGroup: Bool,
        endsGroup: Bool,
        layoutDirection: LayoutDirection = .leftToRight
    ) {
        self.init(
            direction: isOutgoing ? .outgoing : .incoming,
            groupPosition: NexusMessageGroupPosition(
                beginsGroup: beginsGroup,
                endsGroup: endsGroup
            ),
            layoutDirection: layoutDirection
        )
    }

    public var tailSide: NexusMessageBubbleSide? {
        guard groupPosition.showsTail else { return nil }
        return direction.resolvedSide(in: layoutDirection)
    }

    public func inset(by amount: CGFloat) -> Self {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    public func path(in rect: CGRect) -> Path {
        let canvas = rect.insetBy(dx: insetAmount, dy: insetAmount)
        guard canvas.width > 0, canvas.height > 0 else { return Path() }

        let side = direction.resolvedSide(in: layoutDirection)
        let radiiInset = insetAmount
        let outerRadius = max(0, cornerRadius - radiiInset)
        let joinedRadius = min(
            outerRadius,
            max(0, connectedCornerRadius - radiiInset)
        )
        let requestedTailWidth = max(
            0,
            NexusMessageMetrics.tailWidth - radiiInset
        )
        let requestedTailHeight = max(
            0,
            NexusMessageMetrics.tailHeight - radiiInset
        )
        let maximumTailHeight = max(
            0,
            canvas.height - min(outerRadius, canvas.height / 2) - 1
        )
        let tailHeight = groupPosition.showsTail
            ? min(requestedTailHeight, maximumTailHeight)
            : 0
        let tailWidth = tailHeight > 0
            ? min(requestedTailWidth, canvas.width * 0.28)
            : 0
        let hasTail = tailWidth > 0 && tailHeight > 0

        let body = CGRect(
            x: hasTail && side == .left
                ? canvas.minX + tailWidth
                : canvas.minX,
            y: canvas.minY,
            width: max(0, canvas.width - (hasTail ? tailWidth : 0)),
            height: canvas.height
        )
        guard body.width > 0, body.height > 0 else { return Path() }

        var corners = CornerRadii(
            topLeft: outerRadius,
            topRight: outerRadius,
            bottomLeft: outerRadius,
            bottomRight: outerRadius
        )
        corners.connectSenderSide(
            side,
            position: groupPosition,
            joinedRadius: joinedRadius
        )
        corners.clamp(to: body.size)

        return Self.makePath(
            canvas: canvas,
            body: body,
            corners: corners,
            tailSide: hasTail ? side : nil,
            tailWidth: tailWidth,
            tailHeight: tailHeight
        )
    }
}

private extension NexusMessageBubbleShape {
    struct CornerRadii {
        var topLeft: CGFloat
        var topRight: CGFloat
        var bottomLeft: CGFloat
        var bottomRight: CGFloat

        mutating func connectSenderSide(
            _ side: NexusMessageBubbleSide,
            position: NexusMessageGroupPosition,
            joinedRadius: CGFloat
        ) {
            switch (side, position) {
            case (.left, .single), (.left, .first):
                bottomLeft = joinedRadius
            case (.left, .middle), (.left, .last):
                topLeft = joinedRadius
                bottomLeft = joinedRadius
            case (.right, .single), (.right, .first):
                bottomRight = joinedRadius
            case (.right, .middle), (.right, .last):
                topRight = joinedRadius
                bottomRight = joinedRadius
            }
        }

        mutating func clamp(to size: CGSize) {
            let maximum = max(0, min(size.width, size.height) / 2)
            topLeft = min(maximum, topLeft)
            topRight = min(maximum, topRight)
            bottomLeft = min(maximum, bottomLeft)
            bottomRight = min(maximum, bottomRight)
        }
    }

    static func makePath(
        canvas: CGRect,
        body: CGRect,
        corners: CornerRadii,
        tailSide: NexusMessageBubbleSide?,
        tailWidth: CGFloat,
        tailHeight: CGFloat
    ) -> Path {
        var path = Path()
        path.move(to: CGPoint(
            x: body.minX + corners.topLeft,
            y: body.minY
        ))
        path.addLine(to: CGPoint(
            x: body.maxX - corners.topRight,
            y: body.minY
        ))
        path.addQuadCurve(
            to: CGPoint(
                x: body.maxX,
                y: body.minY + corners.topRight
            ),
            control: CGPoint(x: body.maxX, y: body.minY)
        )

        if tailSide == .right {
            addRightTail(
                to: &path,
                canvas: canvas,
                body: body,
                bottomRadius: corners.bottomRight,
                tailWidth: tailWidth,
                tailHeight: tailHeight
            )
        } else {
            path.addLine(to: CGPoint(
                x: body.maxX,
                y: body.maxY - corners.bottomRight
            ))
            path.addQuadCurve(
                to: CGPoint(
                    x: body.maxX - corners.bottomRight,
                    y: body.maxY
                ),
                control: CGPoint(x: body.maxX, y: body.maxY)
            )
        }

        if tailSide != .left {
            path.addLine(to: CGPoint(
                x: body.minX + corners.bottomLeft,
                y: body.maxY
            ))
        }

        if tailSide == .left {
            addLeftTail(
                to: &path,
                canvas: canvas,
                body: body,
                bottomRadius: corners.bottomLeft,
                tailWidth: tailWidth,
                tailHeight: tailHeight
            )
        } else {
            path.addQuadCurve(
                to: CGPoint(
                    x: body.minX,
                    y: body.maxY - corners.bottomLeft
                ),
                control: CGPoint(x: body.minX, y: body.maxY)
            )
        }

        path.addLine(to: CGPoint(
            x: body.minX,
            y: body.minY + corners.topLeft
        ))
        path.addQuadCurve(
            to: CGPoint(
                x: body.minX + corners.topLeft,
                y: body.minY
            ),
            control: CGPoint(x: body.minX, y: body.minY)
        )
        path.closeSubpath()
        return path
    }

    static func addRightTail(
        to path: inout Path,
        canvas: CGRect,
        body: CGRect,
        bottomRadius: CGFloat,
        tailWidth: CGFloat,
        tailHeight: CGFloat
    ) {
        let attachment = CGPoint(
            x: body.maxX,
            y: body.maxY - tailHeight
        )
        let tip = CGPoint(
            x: canvas.maxX,
            y: body.maxY - min(1, tailHeight * 0.12)
        )
        let bottom = CGPoint(
            x: body.maxX - bottomRadius,
            y: body.maxY
        )

        path.addLine(to: attachment)
        path.addCurve(
            to: tip,
            control1: CGPoint(
                x: body.maxX,
                y: body.maxY - tailHeight * 0.45
            ),
            control2: CGPoint(
                x: canvas.maxX - tailWidth * 0.42,
                y: tip.y
            )
        )
        path.addCurve(
            to: bottom,
            control1: CGPoint(
                x: canvas.maxX - tailWidth * 0.16,
                y: body.maxY
            ),
            control2: CGPoint(
                x: body.maxX + bottomRadius * 0.55,
                y: body.maxY
            )
        )
    }

    static func addLeftTail(
        to path: inout Path,
        canvas: CGRect,
        body: CGRect,
        bottomRadius: CGFloat,
        tailWidth: CGFloat,
        tailHeight: CGFloat
    ) {
        let bottom = CGPoint(
            x: body.minX + bottomRadius,
            y: body.maxY
        )
        let tip = CGPoint(
            x: canvas.minX,
            y: body.maxY - min(1, tailHeight * 0.12)
        )
        let attachment = CGPoint(
            x: body.minX,
            y: body.maxY - tailHeight
        )

        path.addLine(to: bottom)
        path.addCurve(
            to: tip,
            control1: CGPoint(
                x: body.minX - bottomRadius * 0.55,
                y: body.maxY
            ),
            control2: CGPoint(
                x: canvas.minX + tailWidth * 0.16,
                y: body.maxY
            )
        )
        path.addCurve(
            to: attachment,
            control1: CGPoint(
                x: canvas.minX + tailWidth * 0.42,
                y: tip.y
            ),
            control2: CGPoint(
                x: body.minX,
                y: body.maxY - tailHeight * 0.45
            )
        )
    }
}
