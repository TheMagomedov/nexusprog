import SwiftUI

/// Fade only the message viewport. The wallpaper and floating controls keep
/// their own surfaces, and the mask never changes scroll or hit-test geometry.
struct ConversationTimelineEdgeFade: ViewModifier {
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.colorSchemeContrast) private var contrast

  let viewportHeight: CGFloat
  let topClearance: CGFloat
  let bottomClearance: CGFloat

  func body(content: Content) -> some View {
    if reduceTransparency || contrast == .increased {
      content
    } else {
      let bands = ConversationTimelineFadeBands(
        height: viewportHeight,
        topClearance: topClearance,
        bottomClearance: bottomClearance
      )
      content
        .mask {
          LinearGradient(
            stops: [
              .init(color: .clear, location: 0),
              .init(color: .black, location: bands.top),
              .init(color: .black, location: 1 - bands.bottom),
              .init(color: .clear, location: 1),
            ], startPoint: .top, endPoint: .bottom
          )
          .allowsHitTesting(false)
          .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .overlay(alignment: .top) {
          edgeShade(fromTop: true)
            .frame(height: max(0, viewportHeight) * bands.top)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .overlay(alignment: .bottom) {
          edgeShade(fromTop: false)
            .frame(height: max(0, viewportHeight) * bands.bottom)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
  }

  private func edgeShade(fromTop: Bool) -> some View {
    let shadow = Color.black.opacity(colorScheme == .dark ? 0.12 : 0.045)
    return LinearGradient(
      colors: fromTop ? [shadow, .clear] : [.clear, shadow],
      startPoint: .top, endPoint: .bottom
    )
  }
}

struct ConversationTimelineFadeBands: Equatable {
  let top: CGFloat
  let bottom: CGFloat

  init(height: CGFloat, topClearance: CGFloat, bottomClearance: CGFloat) {
    guard height.isFinite, height > 0 else {
      top = 0
      bottom = 0
      return
    }
    func fraction(_ clearance: CGFloat) -> CGFloat {
      let points = clearance.isFinite ? max(24, clearance + 8) : 24
      // Keep a fully legible centre even with a short landscape or
      // keyboard viewport and an expanded composer.
      return min(0.24, points / height)
    }
    top = fraction(topClearance)
    bottom = fraction(bottomClearance)
  }
}
