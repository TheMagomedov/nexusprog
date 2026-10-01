import SwiftUI

/// A still, theme-aware canvas shared by sheets and editable forms. Native
/// glass panels provide depth; the canvas does not animate behind text input.
public struct NexusFormBackground: View {
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  public init() {}

  public var body: some View {
    Group {
      if reduceTransparency {
        colorScheme == .dark ? NexusColor.ink : Color(white: 0.96)
      } else {
        LinearGradient(
          colors: colorScheme == .dark
            ? [NexusColor.inkElevated, NexusColor.ink]
            : [
              Color(red: 0.93, green: 0.96, blue: 1),
              Color(red: 0.97, green: 0.98, blue: 0.99),
            ],
          startPoint: .topLeading,
          endPoint: .bottomTrailing
        )
      }
    }
    .ignoresSafeArea()
    .accessibilityHidden(true)
  }
}
