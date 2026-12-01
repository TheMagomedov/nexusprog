import NexusDesignSystem
import SwiftUI

/// A compact navigation capsule: only the selection highlight moves. Switching
/// streams must not animate every publication in the list.
struct FeedGlassModePicker: View {
    @FeedReduceMotion private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale
    @Binding var selection: FeedMode
    @Namespace private var highlight

    var body: some View {
        NexusLiquidSurface(shape: RoundedRectangle(
            cornerRadius: dynamicTypeSize.isAccessibilitySize ? 28 : 100,
            style: .continuous
        )) {
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 2))
                : AnyLayout(HStackLayout(spacing: 0))
            layout {
                ForEach(FeedMode.allCases) { mode in
                    Button {
                        guard selection != mode else { return }
                        selection = mode
                    } label: {
                        Text(FeedInterfaceCopy.text(mode.title, locale: locale))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(selection == mode ? Color.primary : .secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .background {
                                if selection == mode {
                                    Capsule()
                                        .fill(Color.primary.opacity(contrast == .increased ? 0.22 : (colorScheme == .dark ? 0.16 : 0.08)))
                                        .overlay {
                                            Capsule()
                                                .strokeBorder(Color.primary.opacity(contrast == .increased ? 0.35 : 0.04), lineWidth: 0.5)
                                        }
                                        .matchedGeometryEffect(id: "feed-selection", in: highlight)
                                }
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selection == mode ? .isSelected : [])
                    .accessibilityIdentifier("feed-mode-\(mode.rawValue)")
                }
            }
            .padding(.horizontal, 3)
            .padding(.vertical, dynamicTypeSize.isAccessibilitySize ? 3 : 0)
            .frame(minHeight: 44)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: selection)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(FeedInterfaceCopy.text("Лента", locale: locale))
        .accessibilityIdentifier("feed-mode")
    }
}
