import NexusDesignSystem
import SwiftUI

/// A wallpaper can be dark while the app (and system clock) remains light.
/// Protect only that system inset; never force the conversation's color scheme.
struct ConversationStatusBarBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @AppStorage private var selectionRawValue: String

    init(accountID: String?) {
        _selectionRawValue = AppStorage(
            wrappedValue: NexusChatBackgroundSelection.automatic.rawValue,
            NexusChatBackgroundPreferences.selectionKey(accountID: accountID)
        )
    }

    private var needsProtection: Bool {
        switch NexusChatBackgroundPreferences.decode(selectionRawValue) {
        case .automatic: false
        case .darkDefault: colorScheme == .light
        case .lightDefault: colorScheme == .dark
        default: true
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let inset = geometry.safeAreaInsets.top
            if needsProtection, inset > 0 {
                let color: Color = colorScheme == .dark ? .black : .white
                let feather: CGFloat = 56
                let height = inset + feather
                LinearGradient(
                    stops: [
                        .init(color: color.opacity(reduceTransparency ? 1 : 0.96), location: 0),
                        .init(color: color.opacity(reduceTransparency ? 1 : 0.90),
                              location: inset * 0.52 / height),
                        .init(color: color.opacity(0.72), location: inset / height),
                        .init(color: color.opacity(0.24), location: (inset + feather * 0.55) / height),
                        .init(color: .clear, location: 1),
                    ], startPoint: .top, endPoint: .bottom
                )
                .frame(height: height)
                .offset(y: -inset)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
