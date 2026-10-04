import SwiftUI

/// Two stationary material overlays soften scrolling messages beneath the
/// floating chrome. They remain bounded to the edges, so the readable middle
/// retains its native touch and accessibility hit testing.
struct ConversationTimelineEdgeFade: ViewModifier {
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.colorSchemeContrast) private var contrast
  @State private var safeAreaInsets = EdgeInsets()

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
    if reduceTransparency || contrast == .increased {
      content.mask {
        LinearGradient(stops: [
          .init(color: .clear, location: 0),
          .init(color: .clear, location: bands.topHiddenEnd),
          .init(color: bands.hasReadableArea ? .black : .clear, location: bands.topVisibleStart),
          .init(color: bands.hasReadableArea ? .black : .clear, location: bands.bottomVisibleEnd),
          .init(color: .clear, location: bands.bottomHiddenStart),
          .init(color: .clear, location: 1),
        ], startPoint: .top, endPoint: .bottom)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
      }
      .contentShape(Rectangle())
    } else {
      let topHeight = viewportHeight * bands.topVisibleStart + safeAreaInsets.top
      let bottomHeight = viewportHeight * (1 - bands.bottomVisibleEnd) + safeAreaInsets.bottom
      content
        .background {
          GeometryReader { geometry in
            Color.clear
              .onChange(of: geometry.safeAreaInsets, initial: true) { _, insets in
                safeAreaInsets = insets
              }
          }
          .allowsHitTesting(false)
          .accessibilityHidden(true)
        }
        .overlay(alignment: .top) {
          edgeMaterial(height: topHeight,
                       solidFraction: topHeight > 0 ? (viewportHeight * bands.topHiddenEnd + safeAreaInsets.top) / topHeight : 0,
                       isTop: true)
            .offset(y: -safeAreaInsets.top)
        }
        .overlay(alignment: .bottom) {
          edgeMaterial(height: bottomHeight,
                       solidFraction: bottomHeight > 0 ? (viewportHeight * (1 - bands.bottomHiddenStart) + safeAreaInsets.bottom) / bottomHeight : 0,
                       isTop: false)
            .offset(y: safeAreaInsets.bottom)
        }
    }
  }

  private func edgeMaterial(height: CGFloat, solidFraction: CGFloat, isTop: Bool) -> some View {
    Rectangle()
      .fill(.regularMaterial)
      .frame(height: height.isFinite ? max(0, height) : 0)
      .mask {
        LinearGradient(stops: [
          .init(color: .black, location: 0),
          .init(color: .black.opacity(0.94), location: min(1, max(0, solidFraction))),
          .init(color: .clear, location: 1),
        ], startPoint: isTop ? .top : .bottom, endPoint: isTop ? .bottom : .top)
      }
      .allowsHitTesting(false)
      .accessibilityHidden(true)
  }
}

struct ConversationTimelineFadeBands: Equatable {
  static let featherLength: CGFloat = 32
  let topHiddenEnd: CGFloat
  let topVisibleStart: CGFloat
  let bottomVisibleEnd: CGFloat
  let bottomHiddenStart: CGFloat
  let hasReadableArea: Bool
  /// The unblurred interval in viewport points. Read receipts must use the
  /// same boundaries as the visual effect, not count its feather as exposure.
  let readableBounds: ClosedRange<CGFloat>?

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
      readableBounds = nil
      return
    }
    func inset(_ clearance: CGFloat) -> CGFloat {
      clearance.isFinite ? min(height, max(0, clearance)) : 0
    }
    let top = inset(topClearance)
    let bottom = max(top, height - inset(bottomClearance))
    let readableHeight = bottom - top
    // Only the narrow feather reaches into the readable message area;
    // the rest of each material band sits beneath the floating chrome.
    let ramp = min(feather.isFinite ? max(0, feather) : 0,
                   readableHeight / 3)
    topHiddenEnd = top / height
    topVisibleStart = (top + ramp) / height
    bottomVisibleEnd = (bottom - ramp) / height
    bottomHiddenStart = bottom / height
    hasReadableArea = readableHeight > 0
    readableBounds = hasReadableArea ? (top + ramp)...(bottom - ramp) : nil
  }

  /// Preserve the existing partial-row read threshold, but require those
  /// pixels to be in the fully readable part of the message viewport.
  func containsReadablePortion(of frame: CGRect) -> Bool {
    guard let readableBounds,
          frame.minY.isFinite, frame.maxY.isFinite,
          frame.height.isFinite, frame.height > 0 else { return false }
    let overlap = min(frame.maxY, readableBounds.upperBound)
      - max(frame.minY, readableBounds.lowerBound)
    let required = min(32, max(1, frame.height * 0.35))
    return overlap >= required
  }
}
