import SwiftUI

/// The code-native Nexus speech mark used by authentication, privacy and
/// branded empty states. It intentionally avoids a font glyph so the mark
/// keeps the same geometry at every Dynamic Type size and on every platform.
public struct NexusLogoGlyph: View {
    private let size: CGFloat
    private let tint: Color

    public init(size: CGFloat = 64, tint: Color = .white) {
        self.size = size
        self.tint = tint
    }

    public var body: some View {
        ZStack {
            NexusSpeechOutline()
                .stroke(
                    tint,
                    style: StrokeStyle(
                        lineWidth: max(1.5, size * 0.075),
                        lineCap: .round,
                        lineJoin: .round
                    )
                )

            NexusLetterMark()
                .stroke(
                    tint,
                    style: StrokeStyle(
                        lineWidth: max(2, size * 0.115),
                        lineCap: .round,
                        lineJoin: .round
                    )
                )
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

public struct NexusBrandMark: View {
    private let size: CGFloat

    public init(size: CGFloat = 88) {
        self.size = size
    }

    public var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.29, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.08, green: 0.86, blue: 0.95),
                            NexusColor.electricBlue,
                            Color(red: 0.02, green: 0.34, blue: 0.98),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Color.white.opacity(0.48),
                            NexusColor.cyan.opacity(0.10),
                            .clear,
                        ],
                        center: .topLeading,
                        startRadius: 0,
                        endRadius: size * 0.68
                    )
                )
                .frame(width: size * 1.12, height: size * 1.12)
                .offset(x: -size * 0.19, y: -size * 0.20)
                .blur(radius: size * 0.035)
                .blendMode(.screen)

            RoundedRectangle(cornerRadius: size * 0.29, style: .continuous)
                .stroke(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.62),
                            Color.white.opacity(0.10),
                            NexusColor.cyan.opacity(0.52),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: max(1, size * 0.018)
                )

            NexusLogoGlyph(size: size * 0.72)
                .shadow(
                    color: Color.black.opacity(0.20),
                    radius: size * 0.035,
                    y: size * 0.018
                )
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(
            cornerRadius: size * 0.29,
            style: .continuous
        ))
        .shadow(
            color: NexusColor.electricBlue.opacity(0.34),
            radius: size * (size < 64 ? 0.12 : 0.24),
            y: size * (size < 64 ? 0.06 : 0.12)
        )
        .accessibilityHidden(true)
    }
}

private struct NexusSpeechOutline: Shape {
    func path(in rect: CGRect) -> Path {
        let x = rect.minX
        let y = rect.minY
        let width = rect.width
        let height = rect.height

        var path = Path()
        path.move(to: CGPoint(x: x + width * 0.275, y: y + height * 0.685))
        path.addLine(to: CGPoint(x: x + width * 0.205, y: y + height * 0.845))
        path.addLine(to: CGPoint(x: x + width * 0.372, y: y + height * 0.775))
        path.addCurve(
            to: CGPoint(x: x + width * 0.548, y: y + height * 0.790),
            control1: CGPoint(x: x + width * 0.420, y: y + height * 0.792),
            control2: CGPoint(x: x + width * 0.486, y: y + height * 0.801)
        )
        path.addCurve(
            to: CGPoint(x: x + width * 0.855, y: y + height * 0.515),
            control1: CGPoint(x: x + width * 0.747, y: y + height * 0.770),
            control2: CGPoint(x: x + width * 0.865, y: y + height * 0.667)
        )
        path.addCurve(
            to: CGPoint(x: x + width * 0.536, y: y + height * 0.170),
            control1: CGPoint(x: x + width * 0.884, y: y + height * 0.330),
            control2: CGPoint(x: x + width * 0.747, y: y + height * 0.176)
        )
        path.addCurve(
            to: CGPoint(x: x + width * 0.145, y: y + height * 0.455),
            control1: CGPoint(x: x + width * 0.306, y: y + height * 0.163),
            control2: CGPoint(x: x + width * 0.151, y: y + height * 0.284)
        )
        path.addCurve(
            to: CGPoint(x: x + width * 0.275, y: y + height * 0.685),
            control1: CGPoint(x: x + width * 0.140, y: y + height * 0.563),
            control2: CGPoint(x: x + width * 0.189, y: y + height * 0.638)
        )
        path.closeSubpath()
        return path
    }
}

private struct NexusLetterMark: Shape {
    func path(in rect: CGRect) -> Path {
        let x = rect.minX
        let y = rect.minY
        let width = rect.width
        let height = rect.height

        var path = Path()
        path.move(to: CGPoint(x: x + width * 0.355, y: y + height * 0.645))
        path.addLine(to: CGPoint(x: x + width * 0.385, y: y + height * 0.350))
        path.addLine(to: CGPoint(x: x + width * 0.605, y: y + height * 0.642))
        path.addLine(to: CGPoint(x: x + width * 0.638, y: y + height * 0.347))
        return path
    }
}
