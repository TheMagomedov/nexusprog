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
    #expect(ProfileAvatarPickerMetrics.regularAvatarSize >= 44)
    #expect(
      ProfileAvatarPickerMetrics.accessibilityAvatarSize
        >= ProfileAvatarPickerMetrics.regularAvatarSize
    )
    #expect(
      ProfileAvatarPickerMetrics.regularMinimumCellWidth
        > ProfileAvatarPickerMetrics.regularAvatarSize
    )
    #expect(
      ProfileAvatarPickerMetrics.previewAvatarSize
        > ProfileAvatarPickerMetrics.accessibilityAvatarSize
    )
    #expect(
      ProfileAvatarPickerMetrics.previewHeight
        > ProfileAvatarPickerMetrics.previewAvatarSize
    )
  }

  @Test("Nexi avatar collection has a stable inclusive preview label")
  func nexiAvatarPickerCopy() {
    #expect(ProfileAvatarPickerCopy.collectionTitle == "Nexi и друзья")
    #expect(
      ProfileAvatarPickerCopy.previewTitle(for: nil)
        == ProfileAvatarPickerCopy.previewPrompt
    )
    #expect(
      ProfileAvatarPickerCopy.previewTitle(
        for: ProfileSuggestedAvatar.all[1]
      ) == "Волшебник"
    )
  }

  @Test("Every suggested Nexi avatar is unique and packaged as a valid upload")
  func suggestedAvatarResources() throws {
    let avatars = ProfileSuggestedAvatar.all

    #expect(avatars.count == 55)
    #expect(Set(avatars.map(\.id)).count == avatars.count)
    #expect(Set(avatars.map(\.resourceName)).count == avatars.count)
    #expect(avatars.allSatisfy { !$0.title.isEmpty })

    for avatar in avatars {
      #expect(avatar.resourceURL() != nil, "Missing \(avatar.resourceName)")
      let upload = try avatar.makeUpload()
      #expect(!upload.data.isEmpty)
      #expect(upload.data.count <= AvatarUpload.maximumByteCount)
      #expect(upload.fileName == "nexi_\(avatar.id).png")
      #expect(upload.mediaType == .png)
    }
  }
}
