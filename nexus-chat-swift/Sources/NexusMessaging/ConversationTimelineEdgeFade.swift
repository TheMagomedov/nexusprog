import SwiftUI

/// Fade only the message viewport. The wallpaper and floating controls keep
/// their own surfaces, and the mask never changes scroll or hit-test geometry.
struct ConversationTimelineEdgeFade: ViewModifier {
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.colorSchemeContrast) private var contrast

  let viewportHeight: CGFloat
  let topClearance: CGFloat
  let bottomClearance: CGFloat

  func body(content: Content) -> some View {
    let bands = ConversationTimelineFadeBands(
      height: viewportHeight,
      topClearance: topClearance,
      bottomClearance: bottomClearance,
      feather: reduceTransparency || contrast == .increased ? 0 :
        ConversationTimelineFadeBands.featherLength
    )
    content
      .mask {
        LinearGradient(
          stops: [
            .init(color: .clear, location: 0),
            .init(color: .clear, location: bands.topHiddenEnd),
            .init(color: bands.hasReadableArea ? .black : .clear,
                  location: bands.topVisibleStart),
            .init(color: bands.hasReadableArea ? .black : .clear,
                  location: bands.bottomVisibleEnd),
            .init(color: .clear, location: bands.bottomHiddenStart),
            .init(color: .clear, location: 1),
          ], startPoint: .top, endPoint: .bottom
        )
        .allowsHitTesting(false)
        .accessibilityHidden(true)
      }
      .contentShape(Rectangle())
  }
}

struct ConversationTimelineFadeBands: Equatable {
  static let featherLength: CGFloat = 20
  let topHiddenEnd: CGFloat
  let topVisibleStart: CGFloat
  let bottomVisibleEnd: CGFloat
  let bottomHiddenStart: CGFloat
  let hasReadableArea: Bool

  init(
    height: CGFloat,
    topClearance: CGFloat,
    bottomClearance: CGFloat,
    feather: CGFloat = ConversationTimelineFadeBands.featherLength
  ) {
    guard height.isFinite, height > 0 else {
      topHiddenEnd = 0
      topVisibleStart = 0
      bottomVisibleEnd = 1
      bottomHiddenStart = 1
      hasReadableArea = true
      return
    }
    func inset(_ clearance: CGFloat) -> CGFloat {
      clearance.isFinite ? min(height, max(0, clearance)) : 0
    }
    let top = inset(topClearance)
    let bottom = max(top, height - inset(bottomClearance))
    let readableHeight = bottom - top
    // Fade immediately before the floating chrome, not across the whole
    // chrome height. The wallpaper itself is never shaded or masked.
    let ramp = min(feather.isFinite ? max(0, feather) : 0,
                   readableHeight / 3)
    topHiddenEnd = top / height
    topVisibleStart = (top + ramp) / height
    bottomVisibleEnd = (bottom - ramp) / height
    bottomHiddenStart = bottom / height
    hasReadableArea = readableHeight > 0
  }
}
