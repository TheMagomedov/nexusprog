import SwiftUI

/// Settings use flat, grouped surfaces. Glass remains on navigation controls;
/// long forms do not stack refracting panels behind every row.
enum ProfileGroupedPalette {
    static func background(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? .black : Color(red: 239 / 255, green: 239 / 255, blue: 244 / 255)
    }

    static func row(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 28 / 255, green: 28 / 255, blue: 29 / 255) : .white
    }
}

struct ProfileGroupedBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View { ProfileGroupedPalette.background(colorScheme).ignoresSafeArea() }
}

struct ProfileGroupedSurface<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    private let cornerRadius: CGFloat
    private let content: Content

    init(cornerRadius: CGFloat = 26, @ViewBuilder content: () -> Content) {
        self.cornerRadius = cornerRadius
        self.content = content()
    }

    var body: some View {
        content
            .background(ProfileGroupedPalette.row(colorScheme), in: RoundedRectangle(cornerRadius: cornerRadius))
            .overlay {
                if contrast == .increased {
                    RoundedRectangle(cornerRadius: cornerRadius).stroke(Color.primary.opacity(0.22), lineWidth: 1)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
    }
}
