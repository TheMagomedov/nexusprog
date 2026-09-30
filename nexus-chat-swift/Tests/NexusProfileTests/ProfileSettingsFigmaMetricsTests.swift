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
    #expect((-12 ... -8).contains(
      ProfileSettingsFigmaMetrics.compactToolbarVerticalOffset
    ))
    #expect(ProfileSettingsFigmaMetrics.headerOrbSize >= 44)
    #expect(ProfileSettingsFigmaMetrics.headerEditMinimumWidth >= 44)
    #expect(
      ProfileSettingsFigmaMetrics.compactThreshold(heroHeight: 268) == 152
    )
    #expect(
      ProfileSettingsFigmaMetrics.compactThreshold(heroHeight: 464) == 348
    )
  }

  @Test("Compact profile chrome fades in smoothly without duplicate identity")
  func compactHeaderAndIdentityStaging() {
    let heroHeight = ProfileSettingsFigmaMetrics.regularHeroHeight
    let threshold = ProfileSettingsFigmaMetrics.compactThreshold(
      heroHeight: heroHeight
    )

    #expect(ProfileSettingsFigmaMetrics.compactHeaderProgress(
      scrollOffset: threshold - 39,
      heroHeight: heroHeight,
      reduceMotion: false
    ) == 0)
    let midpoint = ProfileSettingsFigmaMetrics.compactHeaderProgress(
      scrollOffset: threshold - 19,
      heroHeight: heroHeight,
      reduceMotion: false
    )
    #expect(midpoint > 0.45 && midpoint < 0.55)
    #expect(ProfileSettingsFigmaMetrics.compactHeaderProgress(
      scrollOffset: threshold,
      heroHeight: heroHeight,
      reduceMotion: false
    ) == 1)
    #expect(ProfileSettingsFigmaMetrics.compactHeaderProgress(
      scrollOffset: threshold - 1,
      heroHeight: heroHeight,
      reduceMotion: true
    ) == 0)
    #expect(ProfileSettingsFigmaMetrics.compactHeaderProgress(
      scrollOffset: threshold,
      heroHeight: heroHeight,
      reduceMotion: true
    ) == 1)

    #expect(ProfileSettingsFigmaMetrics.collapsedHeroContentOpacity(
      expansionProgress: 0
    ) == 1)
    #expect(ProfileSettingsFigmaMetrics.collapsedHeroContentOpacity(
      expansionProgress: 0.5
    ) == 0)
    #expect(ProfileSettingsFigmaMetrics.expandedHeroIdentityOpacity(
      expansionProgress: 0.5
    ) == 0)
    #expect(ProfileSettingsFigmaMetrics.expandedHeroIdentityOpacity(
      expansionProgress: 1
    ) == 1)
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

  @Test("Profile hero follows pull and scroll with bounded progress")
  func heroInteractiveProgress() {
    #expect(
      ProfileSettingsFigmaMetrics.heroExpansionProgress(
        scrollOffset: 20,
        restingExpanded: false
      ) == 0
    )
    #expect(
      ProfileSettingsFigmaMetrics.heroExpansionProgress(
        scrollOffset: -56,
        restingExpanded: false
      ) == 0.5
    )
    #expect(
      ProfileSettingsFigmaMetrics.heroExpansionProgress(
        scrollOffset: -200,
        restingExpanded: false
      ) == 1
    )
    #expect(
      ProfileSettingsFigmaMetrics.heroExpansionProgress(
        scrollOffset: 98,
        restingExpanded: true
      ) == 0.5
    )
    #expect(
      ProfileSettingsFigmaMetrics.heroExpansionProgress(
        scrollOffset: 300,
        restingExpanded: true
      ) == 0
    )
  }

  @Test("Profile hero height interpolates and settles at stable bounds")
  func heroInterpolatedHeightAndSettle() {
    #expect(ProfileSettingsFigmaMetrics.heroHeight(expansionProgress: -1) == 268)
    #expect(ProfileSettingsFigmaMetrics.heroHeight(expansionProgress: 0.5) == 366)
    #expect(ProfileSettingsFigmaMetrics.heroHeight(expansionProgress: 2) == 464)
    #expect(
      !ProfileSettingsFigmaMetrics.shouldExpandOnRelease(progress: 0.51)
    )
    #expect(
      ProfileSettingsFigmaMetrics.shouldExpandOnRelease(progress: 0.52)
    )
    #expect(
      ProfileSettingsFigmaMetrics.heroScrollCompensation(
        scrollOffset: 98,
        expansionActive: true
      ) == 98
    )
    #expect(
      ProfileSettingsFigmaMetrics.heroScrollCompensation(
        scrollOffset: 300,
        expansionActive: true
      ) == 196
    )
    #expect(
      ProfileSettingsFigmaMetrics.heroScrollCompensation(
        scrollOffset: 98,
        expansionActive: false
      ) == 0
    )
    #expect(
      ProfileSettingsFigmaMetrics.resolvedHeroExpansionProgress(
        progress: 0.5,
        restingExpanded: false,
        reduceMotion: false,
        accessibilitySize: false
      ) == 0.5
    )
    #expect(
      ProfileSettingsFigmaMetrics.resolvedHeroExpansionProgress(
        progress: 0.5,
        restingExpanded: false,
        reduceMotion: true,
        accessibilitySize: false
      ) == 0
    )
    #expect(
      ProfileSettingsFigmaMetrics.resolvedHeroExpansionProgress(
        progress: 0.5,
        restingExpanded: true,
        reduceMotion: true,
        accessibilitySize: false
      ) == 1
    )
    #expect(
      ProfileSettingsFigmaMetrics.resolvedHeroExpansionProgress(
        progress: 1,
        restingExpanded: true,
        reduceMotion: false,
        accessibilitySize: true
      ) == 0
    )
  }

  @Test("Compact editor controls preserve complete labels and touch targets")
  func compactEditorGeometry() {
    #expect(ProfileEditorMetrics.navigationButtonMinWidth >= 88)
    #expect(ProfileEditorMetrics.avatarSize == 116)
    #expect(ProfileEditorMetrics.groupRadius == 26)
    #expect(ProfileEditorMetrics.rowMinHeight >= 44)
    #expect(ProfileAvatarPickerMetrics.cardRadius >= 20)
    #expect(ProfileAvatarPickerMetrics.previewAvatarSize >= 120)
    #expect(
      ProfileAvatarPickerMetrics.previewHeight
        > ProfileAvatarPickerMetrics.previewAvatarSize
    )
  }

  @Test("Photo-only avatar picker keeps clear neutral copy")
  func avatarPickerCopy() {
    #expect(ProfileAvatarPickerCopy.previewTitle == "Ваше фото")
    #expect(ProfileAvatarPickerCopy.previewSubtitle.contains("медиатеки"))
  }
}
