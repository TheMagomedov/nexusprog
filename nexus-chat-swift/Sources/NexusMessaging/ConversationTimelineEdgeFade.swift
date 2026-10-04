import SwiftUI

/// Native bars reserve their own scroll-content space. Keeping this decision
/// independent of keyboard/accessory state preserves the timeline's identity.
enum ConversationTimelineEdgeLayout {
  static var usesNativeBars: Bool {
    if #available(iOS 26.0, macOS 26.0, *) { return true }
    return false
  }

  static func contentPadding(chrome: CGFloat, usesNativeBars: Bool, edgeMargin: CGFloat) -> CGFloat {
    let margin = edgeMargin.isFinite ? max(0, edgeMargin) : 0
    let clearance = chrome.isFinite ? max(0, chrome) : 0
    return (usesNativeBars ? 0 : clearance) + margin
  }
}

/// The actual controls are registered with the scroll view, rather than an
/// empty spacer or a painted material band. Earlier systems retain overlays.
struct ConversationTimelineChrome<Top: View, Bottom: View>: ViewModifier {
  let top: Top
  let bottom: Bottom

  @ViewBuilder
  func body(content: Content) -> some View {
    if #available(iOS 26.0, macOS 26.0, *) {
      content
        .safeAreaBar(edge: .top, spacing: 0) { top }
        .safeAreaBar(edge: .bottom, spacing: 0) { bottom }
    } else {
      content
        .overlay(alignment: .top) { top }
        .overlay(alignment: .bottom) { bottom }
    }
  }
}

/// Frames share untransformed layout coordinates, so this works whether safe-area bars
/// inset a scroll view's content or reduce its actual bounds. These values
/// only describe occlusion; they never add another content inset.
struct ConversationTimelineChromeGeometry: Equatable, Sendable {
  var viewport: CGRect?
  var topBar: CGRect?
  var bottomBar: CGRect?

  var clearance: ConversationTimelineClearance? {
    guard let viewport, let topBar, let bottomBar,
          Self.isUsable(viewport), Self.isUsable(topBar), Self.isUsable(bottomBar)
    else { return nil }
    let top = min(viewport.height, max(0, topBar.maxY - viewport.minY))
    let bottom = min(viewport.height, max(0, viewport.maxY - bottomBar.minY))
    return ConversationTimelineClearance(top: top, bottom: bottom, scrollsUnderChrome: top > 0 || bottom > 0)
  }

  mutating func merge(_ other: Self) {
    if let viewport = other.viewport { self.viewport = viewport }
    if let topBar = other.topBar { self.topBar = topBar }
    if let bottomBar = other.bottomBar { self.bottomBar = bottomBar }
  }

  private static func isUsable(_ frame: CGRect) -> Bool {
    frame.minY.isFinite && frame.maxY.isFinite && frame.height > 0
  }
}

struct ConversationTimelineChromeGeometryKey: PreferenceKey {
  static let defaultValue = ConversationTimelineChromeGeometry()

  static func reduce(value: inout ConversationTimelineChromeGeometry,
                     nextValue: () -> ConversationTimelineChromeGeometry) {
    value.merge(nextValue())
  }
}

/// iOS 26 owns the progressive blur through safeAreaBar/scrollEdgeEffectStyle.
/// The fallback only fades content alpha; it never paints an opaque curtain.
struct ConversationTimelineEdgeFade: ViewModifier {
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.colorSchemeContrast) private var contrast

  let viewportHeight: CGFloat
  let topClearance: CGFloat
  let bottomClearance: CGFloat

  @ViewBuilder
  func body(content: Content) -> some View {
    if #available(iOS 26.0, macOS 26.0, *) {
      content
    } else {
      fallback(content)
    }
  }

  private func fallback(_ content: Content) -> some View {
    let bands = ConversationTimelineFadeBands(
      height: viewportHeight,
      topClearance: topClearance,
      bottomClearance: bottomClearance,
      feather: reduceTransparency || contrast == .increased ? 0 :
        ConversationTimelineFadeBands.featherLength
    )
    return content
      .clipped()
      .mask {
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
  }
}

struct ConversationTimelineFadeBands: Equatable {
  static let featherLength: CGFloat = 32
  let topHiddenEnd: CGFloat
  let topVisibleStart: CGFloat
  let bottomVisibleEnd: CGFloat
  let bottomHiddenStart: CGFloat
  let hasReadableArea: Bool
  /// A conservative reading interval in viewport points. On older systems
  /// this matches the alpha feather. Native blur coverage is system-owned;
  /// its exact extent is not exposed by the public scroll-edge API.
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
    // Reserve an interior margin in addition to the actual chrome overlap.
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
