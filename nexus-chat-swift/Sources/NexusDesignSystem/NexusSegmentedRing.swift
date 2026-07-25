import SwiftUI

/// Compact story-style progress ring. `true` means that a segment has already
/// been viewed; no placeholder segment is drawn when the server has no story.
public struct NexusSegmentedRing: View {
    private let viewed: [Bool]
    private let lineWidth: CGFloat
    private let gapDegrees: Double
    private let activeColor: Color
    private let viewedColor: Color

    public init(
        viewed: [Bool],
        lineWidth: CGFloat = 2.5,
        gapDegrees: Double = 5,
        activeColor: Color = NexusColor.electricBlue,
        viewedColor: Color = Color.secondary.opacity(0.48)
    ) {
        self.viewed = Array(viewed.prefix(32))
        self.lineWidth = lineWidth
        self.gapDegrees = gapDegrees
        self.activeColor = activeColor
        self.viewedColor = viewedColor
    }

    public var body: some View {
        Canvas { context, size in
            guard !viewed.isEmpty else { return }
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = max(0, min(size.width, size.height) / 2 - lineWidth / 2)
            let count = viewed.count
            let full = 360.0 / Double(count)
            let gap = count == 1 ? 0 : min(gapDegrees, full * 0.30)

            for index in viewed.indices {
                let start = -90.0 + full * Double(index) + gap / 2
                let end = -90.0 + full * Double(index + 1) - gap / 2
                var path = Path()
                path.addArc(
                    center: center,
                    radius: radius,
                    startAngle: .degrees(start),
                    endAngle: .degrees(end),
                    clockwise: false
                )
                context.stroke(
                    path,
                    with: .color(viewed[index] ? viewedColor : activeColor),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}
