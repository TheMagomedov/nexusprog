import NexusDesignSystem
import SwiftUI

/// The glass is reserved for navigation; only the small selection highlight
/// moves. Switching streams must not animate every publication in the list.
struct FeedGlassModePicker: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale
    @Binding var selection: FeedMode
    @Namespace private var highlight

    var body: some View {
        NexusLiquidSurface(shape: RoundedRectangle(cornerRadius: dynamicTypeSize.isAccessibilitySize ? 28 : 100)) {
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 2))
                : AnyLayout(HStackLayout(spacing: 0))
            layout {
                ForEach(FeedMode.allCases) { mode in
                    Button { selection = mode } label: {
                        Text(FeedInterfaceCopy.text(mode.title, locale: locale))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(selection == mode ? Color.primary : .secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, dynamicTypeSize.isAccessibilitySize ? 10 : 8)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background {
                                if selection == mode {
                                    Capsule()
                                        .fill(Color.primary.opacity(contrast == .increased ? 0.22 : 0.10))
                                        .overlay { Capsule().strokeBorder(Color.primary.opacity(0.04), lineWidth: 0.5) }
                                        .matchedGeometryEffect(id: "feed-selection", in: highlight)
                                }
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selection == mode ? .isSelected : [])
                    .accessibilityIdentifier("feed-mode-\(mode.rawValue)")
                }
            }
            .padding(4)
            .animation(NexusLiquidMotion.morph(reduceMotion: reduceMotion), value: selection)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(FeedInterfaceCopy.text("Лента", locale: locale))
        .accessibilityIdentifier("feed-mode")
    }
}
