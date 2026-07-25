import CoreGraphics
import Testing
@testable import NexusProfile

@Suite("Settings Figma geometry")
struct ProfileSettingsFigmaMetricsTests {
  @Test("Three profile header states retain the exported frame geometry")
  func headerGeometry() {
    #expect(ProfileSettingsFigmaMetrics.canvasWidth == 402)
    #expect(ProfileSettingsFigmaMetrics.canvasHeight == 874)
    #expect(ProfileSettingsFigmaMetrics.regularHeroHeight == 268)
    #expect(ProfileSettingsFigmaMetrics.expandedHeroHeight == 464)
    #expect(ProfileSettingsFigmaMetrics.compactHeaderHeight == 116)
    #expect(ProfileSettingsFigmaMetrics.compactToolbarHeight == 54)
    #expect(ProfileSettingsFigmaMetrics.headerOrbSize >= 44)
    #expect(ProfileSettingsFigmaMetrics.headerEditMinimumWidth >= 44)
    #expect(
      ProfileSettingsFigmaMetrics.compactThreshold(heroHeight: 268) == 152
    )
    #expect(
      ProfileSettingsFigmaMetrics.compactThreshold(heroHeight: 464) == 348
    )
  }

  @Test("Grouped settings cards match all eight exported sections")
  func groupedCardGeometry() {
    #expect(ProfileSettingsFigmaMetrics.horizontalInset == 16)
    #expect(ProfileSettingsFigmaMetrics.cardWidth == 370)
    #expect(ProfileSettingsFigmaMetrics.cardRadius == 26)
    #expect(ProfileSettingsFigmaMetrics.rowHeight == 52)
    #expect(ProfileSettingsFigmaMetrics.groupSpacing == 24)
    #expect(ProfileSettingsFigmaMetrics.firstGroupTopInset == 16)
    #expect(ProfileSettingsFigmaMetrics.groupRowCounts == [2, 1, 1, 1, 4, 6, 3, 3])
    #expect(
      ProfileSettingsFigmaMetrics.groupRowCounts.map {
        ProfileSettingsFigmaMetrics.groupHeight(rowCount: $0)
      } == [104, 52, 52, 52, 208, 312, 156, 156]
    )
  }

  @Test("Invalid row counts cannot produce negative geometry")
  func negativeRowsFailClosed() {
    #expect(ProfileSettingsFigmaMetrics.groupHeight(rowCount: -1) == 0)
  }

  @Test("Compact editor controls preserve complete labels and touch targets")
  func compactEditorGeometry() {
    #expect(ProfileEditorMetrics.navigationButtonMinWidth >= 88)
    #expect(ProfileEditorMetrics.avatarSize == 116)
    #expect(ProfileEditorMetrics.groupRadius == 26)
    #expect(ProfileEditorMetrics.rowMinHeight >= 44)
  }
}
