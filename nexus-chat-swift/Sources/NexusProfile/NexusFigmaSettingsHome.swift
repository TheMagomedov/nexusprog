import NexusDesignSystem
import NexusDomain
import NexusSettings
import Observation
import SwiftUI

#if canImport(UIKit)
  import UIKit
#elseif canImport(AppKit)
  import AppKit
#endif

/// Geometry extracted from the structured Figma handoff on 2026-07-19.
/// Source frames: Settings `6802:4522`, Expanded `6802:6261`, Scroll `6802:6870`.
enum ProfileSettingsFigmaMetrics {
  static let canvasWidth: CGFloat = 402
  static let canvasHeight: CGFloat = 874
  static let regularHeroHeight: CGFloat = 268
  static let expandedHeroHeight: CGFloat = 464
  static let compactHeaderHeight: CGFloat = 116
  static let compactToolbarHeight: CGFloat = 54
  static let compactToolbarVerticalOffset: CGFloat = -10
  static let compactHeaderFadeDistance: CGFloat = 38
  static let avatarCollapseDistance: CGFloat = 132
  static let headerOrbSize: CGFloat = 48
  static let headerEditMinimumWidth: CGFloat = 68
  static let horizontalInset: CGFloat = 16
  static let cardWidth: CGFloat = 370
  static let cardRadius: CGFloat = 26
  static let rowHeight: CGFloat = 52
  static let groupSpacing: CGFloat = 24
  static let firstGroupTopInset: CGFloat = 16
  static let groupRowCounts = [2, 1, 1, 1, 4, 6, 3, 3]
  static let heroExpansionPullDistance: CGFloat = 112
  static let heroExpansionSettleThreshold: CGFloat = 0.52

  static var heroCollapseDistance: CGFloat {
    expandedHeroHeight - regularHeroHeight
  }

  static func groupHeight(rowCount: Int) -> CGFloat {
    CGFloat(max(0, rowCount)) * rowHeight
  }

  static func compactThreshold(heroHeight: CGFloat) -> CGFloat {
    max(0, heroHeight - compactHeaderHeight)
  }

  static func compactHeaderProgress(
    scrollOffset: CGFloat,
    heroHeight: CGFloat,
    reduceMotion: Bool
  ) -> CGFloat {
    let threshold = compactThreshold(heroHeight: heroHeight)
    if reduceMotion { return scrollOffset >= threshold ? 1 : 0 }
    return smoothRamp(
      scrollOffset,
      from: max(0, threshold - compactHeaderFadeDistance),
      to: threshold
    )
  }

  /// The two profile identities never cross-fade over one another. The
  /// compact identity leaves first, then the full-photo identity enters once
  /// the photograph has become the dominant surface.
  static func collapsedHeroContentOpacity(
    expansionProgress: CGFloat
  ) -> CGFloat {
    1 - smoothRamp(expansionProgress, from: 0.08, to: 0.42)
  }

  static func expandedHeroIdentityOpacity(
    expansionProgress: CGFloat
  ) -> CGFloat {
    smoothRamp(expansionProgress, from: 0.58, to: 0.90)
  }

  static func scrollingIdentityOpacity(
    avatarCollapseProgress: CGFloat
  ) -> CGFloat {
    1 - smoothRamp(avatarCollapseProgress, from: 0.28, to: 0.72)
  }

  static func heroExpansionProgress(
    scrollOffset: CGFloat,
    restingExpanded: Bool
  ) -> CGFloat {
    let rawProgress: CGFloat
    if restingExpanded {
      rawProgress = 1 - max(0, scrollOffset) / heroCollapseDistance
    } else {
      rawProgress = max(0, -scrollOffset) / heroExpansionPullDistance
    }
    return min(1, max(0, rawProgress))
  }

  static func heroHeight(expansionProgress: CGFloat) -> CGFloat {
    let boundedProgress = min(1, max(0, expansionProgress))
    return regularHeroHeight
      + (expandedHeroHeight - regularHeroHeight) * boundedProgress
  }

  static func resolvedHeroExpansionProgress(
    progress: CGFloat,
    restingExpanded: Bool,
    reduceMotion: Bool,
    accessibilitySize: Bool
  ) -> CGFloat {
    guard !accessibilitySize else { return 0 }
    let boundedProgress = min(1, max(0, progress))
    guard reduceMotion else { return boundedProgress }
    return restingExpanded && boundedProgress > 0 ? 1 : 0
  }

  static func shouldExpandOnRelease(progress: CGFloat) -> Bool {
    min(1, max(0, progress)) >= heroExpansionSettleThreshold
  }

  static func heroScrollCompensation(
    scrollOffset: CGFloat,
    expansionActive: Bool
  ) -> CGFloat {
    guard expansionActive else { return 0 }
    return min(heroCollapseDistance, max(0, scrollOffset))
  }

  private static func smoothRamp(
    _ value: CGFloat,
    from lowerBound: CGFloat,
    to upperBound: CGFloat
  ) -> CGFloat {
    guard value.isFinite,
          lowerBound.isFinite,
          upperBound.isFinite,
          upperBound > lowerBound
    else { return 0 }
    let unit = min(
      1,
      max(0, (value - lowerBound) / (upperBound - lowerBound))
    )
    return unit * unit * (3 - 2 * unit)
  }
}

struct NexusFigmaSettingsHome<Footer: View>: View {
  @Environment(\.locale) private var locale
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Bindable private var store: ProfileStore

  private let notificationSettingsStore: NotificationSettingsStore?
  private let openRecentCalls: (() -> Void)?
  private let footer: Footer

  @State private var showsExpandedHero = false
  @State private var showsEditor = false
  @State private var showsAvatarPicker = false
  @State private var scrollOffset: CGFloat = 0
  @State private var heroExpansionProgress: CGFloat = 0
  @State private var heroSettleTarget: Bool?

  init(
    store: ProfileStore,
    notificationSettingsStore: NotificationSettingsStore?,
    openRecentCalls: (() -> Void)?,
    @ViewBuilder footer: () -> Footer
  ) {
    self.store = store
    self.notificationSettingsStore = notificationSettingsStore
    self.openRecentCalls = openRecentCalls
    self.footer = footer()
  }

  var body: some View {
    GeometryReader { geometry in
      ZStack(alignment: .top) {
        ProfileGroupedPalette.background(colorScheme)
          .ignoresSafeArea()

        ScrollView {
          LazyVStack(spacing: 0) {
            profileState(safeAreaTop: geometry.safeAreaInsets.top)
              .offset(y: heroScrollCompensation)
              .animation(
                NexusMotion.resolved(.standard, reduceMotion: reduceMotion),
                value: store.profile?.userID
              )

            if store.profile != nil {
              settingsContent
                .padding(.top, heroScrollCompensation)
                .nexusEntrance(offset: 10, delay: 0.04)
            }
          }
          .padding(.bottom, 24)
          .background {
            GeometryReader { proxy in
              Color.clear.preference(
                key: SettingsScrollOffsetPreferenceKey.self,
                value: proxy.frame(in: .named("nexus-settings-scroll")).minY
              )
            }
          }
        }
        .coordinateSpace(name: "nexus-settings-scroll")
        .ignoresSafeArea(edges: .top)
        .scrollIndicators(.hidden)
        .accessibilityIdentifier("settings-scroll")
        .nexusSoftScrollEdges(.top)
        // Remove row detail before it reaches the floating tab bar. A mask
        // reveals this screen's own background instead of darkening the glass.
        .mask(alignment: .bottom) {
          VStack(spacing: 0) {
            Rectangle().fill(.white)
            LinearGradient(
              colors: [.white, .clear],
              startPoint: .top,
              endPoint: .bottom
            )
            .frame(height: 28)
          }
          .ignoresSafeArea(edges: .top)
        }
        .onPreferenceChange(SettingsScrollOffsetPreferenceKey.self) { minY in
          // The native tracker includes adjusted content insets. Only use
          // the legacy coordinate-space fallback where it is unavailable.
          #if os(iOS)
          if #available(iOS 18.0, *) { return }
          #endif
          recordScrollOffset(-minY)
        }
        .nexusTrackScrollOffset(recordScrollOffset)
        .modifier(
          SettingsHeroScrollSettleModifier(
            enabled: !dynamicTypeSize.isAccessibilitySize,
            settle: settleHeroExpansion
          )
        )

        // Keep the system status text readable when a profile photograph or
        // a scrolling row passes behind it. This does not change app appearance.
        VStack(spacing: 0) {
          ProfileGroupedPalette.background(colorScheme).frame(height: geometry.safeAreaInsets.top)
          LinearGradient(
            colors: [ProfileGroupedPalette.background(colorScheme), ProfileGroupedPalette.background(colorScheme).opacity(0)],
            startPoint: .top,
            endPoint: .bottom
          )
          .frame(height: 12)
        }
        .offset(y: -geometry.safeAreaInsets.top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .zIndex(3)

        if let profile = store.profile {
          compactHeader(profile)
            .offset(y: ProfileSettingsFigmaMetrics.compactToolbarVerticalOffset)
            .opacity(compactHeaderOpacity)
            .allowsHitTesting(compactHeaderOpacity > 0.92)
            .accessibilityHidden(compactHeaderOpacity <= 0.92)
            .zIndex(4)
        }
      }
    }
    .profileSettingsHideNavigationBar()
    .sheet(isPresented: $showsEditor) {
      NavigationStack {
        ProfileEditorView(store: store) { showsEditor = false }
      }
      .presentationDetents([.large])
      .presentationDragIndicator(.visible)
    }
    .sheet(isPresented: $showsAvatarPicker) {
      ProfileAvatarPickerView(store: store)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
    .task { await refreshAll() }
    .onChange(of: dynamicTypeSize) { _, newSize in
      guard newSize.isAccessibilitySize else { return }
      showsExpandedHero = false
      heroExpansionProgress = 0
      heroSettleTarget = nil
    }
  }

  @ViewBuilder
  private func profileState(safeAreaTop: CGFloat) -> some View {
    if let profile = store.profile {
      SettingsProfileHero(
        store: store,
        profile: profile,
        hasPlus: store.entitlements?.hasPlus == true,
        expansionProgress: resolvedHeroExpansionProgress,
        avatarCollapseProgress: avatarIslandProgress,
        compactHeaderProgress: compactHeaderProgress,
        safeAreaTop: safeAreaTop,
        edit: { showsEditor = true },
        expand: expandHero,
        collapse: collapseHero
      )
      .frame(height: heroHeight)
      .transition(
        NexusMotion.presentationTransition(reduceMotion: reduceMotion)
      )
      // Keep identifiers and actions on the avatar and header controls;
      // without a container, SwiftUI propagates the hero identifier to them.
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("settings.profile.hero")
    } else {
      SettingsProfileLoadingHero(
        phase: store.profilePhase,
        safeAreaTop: safeAreaTop,
        retry: store.refreshProfile
      )
      .frame(height: ProfileSettingsFigmaMetrics.regularHeroHeight)
      .transition(
        NexusMotion.presentationTransition(reduceMotion: reduceMotion)
      )
    }
  }

  private var settingsContent: some View {
    LazyVStack(spacing: ProfileSettingsFigmaMetrics.groupSpacing) {
      photoGroup
      ownProfileGroup
      accountToolsGroup
      preferencesGroup
      subscriptionGroup

      footer
        .padding(.horizontal, ProfileSettingsFigmaMetrics.horizontalInset)
    }
    .padding(.top, ProfileSettingsFigmaMetrics.firstGroupTopInset)
  }

  private var photoGroup: some View {
    let isBusy = store.isProfileMutationRunning
    return FigmaSettingsGroup {
      Button {
        store.clearMessages()
        showsAvatarPicker = true
      } label: {
        FigmaSettingsRow(
          title: ProfileSettingsCopy.text("Изменить фото профиля", "Change profile photo", locale: locale),
          systemImage: "camera",
          tint: NexusColor.textPrimary,
          iconStyle: .plain,
          showsChevron: false,
          showsProgress: isBusy
        )
      }
      .settingsRowButtonStyle()
      .disabled(isBusy)
      .accessibilityIdentifier("settings.profile.change-avatar")
    }
  }

  private var ownProfileGroup: some View {
    FigmaSettingsGroup {
      NavigationLink {
        NexusOwnProfileDetailsView(store: store) {
          showsEditor = true
        }
      } label: {
        FigmaSettingsRow(
          title: ProfileSettingsCopy.text("Мой профиль", "My profile", locale: locale),
          systemImage: "person.crop.circle.fill",
          tint: Color(red: 1.0, green: 0.19, blue: 0.36)
        )
      }
      .settingsRowButtonStyle()
      .accessibilityIdentifier("settings.profile.open")
    }
  }

  private var accountToolsGroup: some View {
    FigmaSettingsGroup {
      if let openRecentCalls {
        Button(action: openRecentCalls) {
          FigmaSettingsRow(
            title: ProfileSettingsCopy.text("Недавние звонки", "Recent calls", locale: locale),
            systemImage: "phone.fill",
            tint: Color(red: 0.12, green: 0.78, blue: 0.36)
          )
        }
        .settingsRowButtonStyle()
        FigmaSettingsSeparator()
      }

      NavigationLink {
        ActiveSessionsView(store: store)
      } label: {
        FigmaSettingsRow(
          title: ProfileSettingsCopy.text("Устройства", "Devices", locale: locale),
          value: sessionsValue,
          systemImage: "rectangle.stack.fill",
          tint: Color(red: 1.0, green: 0.58, blue: 0.14)
        )
      }
      .settingsRowButtonStyle()
      .accessibilityIdentifier("settings.devices.open")
    }
  }

  private var preferencesGroup: some View {
    FigmaSettingsGroup {
      if let notificationSettingsStore {
        NavigationLink {
          NotificationSettingsView(store: notificationSettingsStore)
        } label: {
          FigmaSettingsRow(
            title: ProfileSettingsCopy.text("Уведомления и звуки", "Notifications and sounds", locale: locale),
            systemImage: "bell.fill",
            tint: Color(red: 1.0, green: 0.20, blue: 0.28)
          )
        }
        .settingsRowButtonStyle()
        .accessibilityIdentifier("settings.notifications.open")
        FigmaSettingsSeparator()
      }

      NavigationLink {
        PrivacySettingsView(store: store)
      } label: {
        FigmaSettingsRow(
          title: ProfileSettingsCopy.text("Конфиденциальность", "Privacy", locale: locale),
          systemImage: "lock.fill",
          tint: Color(red: 0.64, green: 0.65, blue: 0.69)
        )
      }
      .settingsRowButtonStyle()
      .accessibilityIdentifier("settings.privacy.open")
      FigmaSettingsSeparator()

      NavigationLink {
        ProfileDataSettingsView(store: store)
      } label: {
        FigmaSettingsRow(
          title: ProfileSettingsCopy.text("Данные и память", "Data and storage", locale: locale),
          systemImage: "externaldrive.fill",
          tint: Color(red: 0.22, green: 0.82, blue: 0.38)
        )
      }
      .settingsRowButtonStyle()
      .accessibilityIdentifier("settings.storage.open")
      FigmaSettingsSeparator()

      NavigationLink {
        ProfileAppearanceView(store: store)
      } label: {
        FigmaSettingsRow(
          title: ProfileSettingsCopy.text("Оформление", "Appearance", locale: locale),
          value: ProfileSettingsCopy.appearance(store.localPreferences.appearance, locale: locale),
          systemImage: "circle.lefthalf.filled",
          tint: Color(red: 0.17, green: 0.64, blue: 0.98)
        )
      }
      .settingsRowButtonStyle()
      .accessibilityIdentifier("settings.appearance.open")
      FigmaSettingsSeparator()

      NavigationLink {
        ProfileLanguageView(store: store)
      } label: {
        FigmaSettingsRow(
          title: ProfileSettingsCopy.text("Язык", "Language", locale: locale),
          value: store.localPreferences.language.title,
          systemImage: "globe",
          tint: Color(red: 0.67, green: 0.29, blue: 0.92)
        )
      }
      .settingsRowButtonStyle()
      .accessibilityIdentifier("settings.language.open")
    }
  }

  private var subscriptionGroup: some View {
    FigmaSettingsGroup {
      NavigationLink {
        ProfileSubscriptionsView(store: store)
      } label: {
        FigmaSettingsRow(
          title: "Nexus Premium",
          value: subscriptionValue,
          systemImage: "star.fill",
          tint: Color(red: 0.50, green: 0.42, blue: 0.96)
        )
      }
      .settingsRowButtonStyle()
      .accessibilityIdentifier("settings.premium.open")
    }
  }

  private func compactHeader(
    _ profile: UserProfile
  ) -> some View {
    VStack(spacing: 0) {
      NexusLiquidContainer(spacing: 12) {
        HStack(spacing: 12) {
          NavigationLink {
            ProfileQRCodeView(store: store)
          } label: {
            SettingsHeaderCircle(systemImage: "qrcode")
          }
          .buttonStyle(NexusLiquidPressStyle())
          .frame(
            width: ProfileSettingsFigmaMetrics.headerOrbSize,
            height: ProfileSettingsFigmaMetrics.headerOrbSize
          )
          .contentShape(Circle())
          .accessibilityLabel(ProfileSettingsCopy.text("QR-код профиля", "Profile QR code", locale: locale))
          .accessibilityIdentifier("settings-compact-qr")

          Spacer(minLength: 0)
          NexusLiquidCapsule {
            SettingsProfileTitle(
              name: profile.displayName,
              hasPlus: store.entitlements?.hasPlus == true,
              foregroundColor: .primary,
              fontSize: 17
            )
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
          }
          .frame(maxWidth: 154)
          Spacer(minLength: 0)

          Button { showsEditor = true } label: {
            SettingsHeaderCircle(text: ProfileSettingsCopy.text("Изм.", "Edit", locale: locale))
          }
          .buttonStyle(NexusLiquidPressStyle())
          .disabled(store.isProfileMutationRunning)
          .accessibilityIdentifier("settings-compact-edit")
        }
      }
      .padding(.horizontal, 16)
      .frame(height: ProfileSettingsFigmaMetrics.compactToolbarHeight)
    }
    // This overlay already starts inside the container's top safe area.
    // The scrolling hero alone extends behind the status bar.
    .frame(height: ProfileSettingsFigmaMetrics.compactToolbarHeight)
    // Each control owns its compact Liquid Glass surface. Leaving the canvas
    // transparent lets the native soft scroll-edge effect dissolve rows under
    // the header instead of turning the whole width into a solid dark bar.
    .background(Color.clear.allowsHitTesting(false))
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("settings-compact-header")
  }

  private var heroHeight: CGFloat {
    ProfileSettingsFigmaMetrics.heroHeight(
      expansionProgress: resolvedHeroExpansionProgress
    )
  }

  private var resolvedHeroExpansionProgress: CGFloat {
    ProfileSettingsFigmaMetrics.resolvedHeroExpansionProgress(
      progress: heroExpansionProgress,
      restingExpanded: showsExpandedHero,
      reduceMotion: reduceMotion,
      accessibilitySize: dynamicTypeSize.isAccessibilitySize
    )
  }

  private var heroScrollCompensation: CGFloat {
    ProfileSettingsFigmaMetrics.heroScrollCompensation(
      scrollOffset: scrollOffset,
      expansionActive: showsExpandedHero
    )
  }

  private var compactHeaderOpacity: Double {
    Double(ProfileSettingsFigmaMetrics.compactHeaderProgress(
      scrollOffset: scrollOffset,
      heroHeight: heroHeight,
      reduceMotion: reduceMotion
    ))
  }

  private var compactHeaderProgress: CGFloat {
    ProfileSettingsFigmaMetrics.compactHeaderProgress(
      scrollOffset: scrollOffset,
      heroHeight: heroHeight,
      reduceMotion: reduceMotion
    )
  }

  private var avatarIslandProgress: CGFloat {
    min(
      1,
      max(
        0,
        scrollOffset / ProfileSettingsFigmaMetrics.avatarCollapseDistance
      )
    )
  }

  private var sessionsValue: String? {
    switch store.sessionsPhase {
    case .idle, .loading: return nil
    case .loaded: return store.sessions.isEmpty ? nil : "\(store.sessions.count)"
    case .failed: return "—"
    }
  }

  private var subscriptionValue: String? {
    guard let entitlements = store.entitlements else { return nil }
    if entitlements.plan == .free { return nil }
    if entitlements.plan == .unverified {
      return ProfileSettingsCopy.text("Тариф не подтверждён", "Plan unverified", locale: locale)
    }
    return entitlements.plan.title
  }

  @MainActor
  private func refreshAll() async {
    store.loadProfile()
    store.loadEntitlements()
    store.loadSessions()
    await store.waitForProfileOperation()
    await store.waitForEntitlementsOperation()
    await store.waitForSessionOperation()
  }

  private func expandHero() {
    guard !dynamicTypeSize.isAccessibilitySize else { return }
    heroSettleTarget = nil
    withAnimation(NexusLiquidMotion.morph(reduceMotion: reduceMotion)) {
      showsExpandedHero = true
      heroExpansionProgress = 1
    }
  }

  private func collapseHero() {
    guard !dynamicTypeSize.isAccessibilitySize else { return }
    heroSettleTarget = nil
    withAnimation(NexusLiquidMotion.morph(reduceMotion: reduceMotion)) {
      showsExpandedHero = false
      heroExpansionProgress = 0
    }
  }

  private func updateHeroExpansion(for contentOffset: CGFloat) {
    guard !dynamicTypeSize.isAccessibilitySize else {
      showsExpandedHero = false
      heroExpansionProgress = 0
      heroSettleTarget = nil
      return
    }

    if heroSettleTarget != nil {
      if contentOffset >= -0.5 {
        heroSettleTarget = nil
      }
      return
    }

    let progress = ProfileSettingsFigmaMetrics.heroExpansionProgress(
      scrollOffset: contentOffset,
      restingExpanded: showsExpandedHero
    )
    heroExpansionProgress = progress
  }

  private func recordScrollOffset(_ contentOffset: CGFloat) {
    scrollOffset = max(0, contentOffset)
    updateHeroExpansion(for: contentOffset)
  }

  private func settleHeroExpansion() {
    guard !dynamicTypeSize.isAccessibilitySize, !showsExpandedHero else {
      return
    }
    let expands = ProfileSettingsFigmaMetrics.shouldExpandOnRelease(
      progress: heroExpansionProgress
    )
    heroSettleTarget = expands
    withAnimation(NexusLiquidMotion.morph(reduceMotion: reduceMotion)) {
      showsExpandedHero = expands
      heroExpansionProgress = expands ? 1 : 0
    }
  }
}

private struct SettingsProfileHero: View {
  @Environment(\.locale) private var locale
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Bindable var store: ProfileStore
  let profile: UserProfile
  let hasPlus: Bool
  let expansionProgress: CGFloat
  let avatarCollapseProgress: CGFloat
  let compactHeaderProgress: CGFloat
  let safeAreaTop: CGFloat
  let edit: () -> Void
  let expand: () -> Void
  let collapse: () -> Void

  var body: some View {
    GeometryReader { geometry in
      ZStack {
        SettingsNexusProfileBackdrop()
          .opacity(1 - boundedExpansionProgress)

        expandedBackdrop
          .frame(width: geometry.size.width, height: geometry.size.height)
          .clipped()
          .scaleEffect(
            reduceMotion ? 1 : 1.04 - 0.04 * boundedExpansionProgress
          )
          .opacity(boundedExpansionProgress)

        LinearGradient(
          colors: [.clear, .black.opacity(0.08), .black.opacity(0.78)],
          startPoint: .top,
          endPoint: .bottom
        )
        .opacity(boundedExpansionProgress)

        collapsedContent
          .opacity(collapsedHeroContentOpacity)
          .scaleEffect(
            reduceMotion ? 1 : 1 - 0.04 * boundedExpansionProgress,
            anchor: .bottom
          )
          .offset(
            y: reduceMotion ? 0 : -10 * boundedExpansionProgress
          )
          .allowsHitTesting(boundedExpansionProgress < 0.5)
          .accessibilityHidden(boundedExpansionProgress >= 0.5)

        VStack(spacing: 0) {
          Color.clear.frame(
            height: safeAreaTop + ProfileSettingsFigmaMetrics.headerOrbSize
          )
          Spacer(minLength: 20)
          identity(foreground: .white, centered: false)
            .padding(.horizontal, ProfileSettingsFigmaMetrics.horizontalInset)
            .padding(.bottom, 18)
        }
        .opacity(expandedHeroIdentityOpacity)
        .offset(
          y: reduceMotion ? 0 : 12 * (1 - boundedExpansionProgress)
        )
        .allowsHitTesting(false)
        .accessibilityHidden(boundedExpansionProgress < 0.5)

        headerControls
          .padding(.top, safeAreaTop)
          .frame(maxHeight: .infinity, alignment: .top)
          .opacity(headerControlsOpacity)
          .allowsHitTesting(headerControlsOpacity > 0.55)
          .accessibilityHidden(headerControlsOpacity <= 0.55)
      }
      .clipped()
      .contentShape(Rectangle())
    }
    .modifier(
      SettingsHeroCollapseAccessibilityModifier(
        enabled: boundedExpansionProgress > 0.92,
        collapse: collapse
      )
    )
  }

  private var collapsedContent: some View {
    VStack(spacing: 0) {
      Color.clear.frame(
        height: safeAreaTop + ProfileSettingsFigmaMetrics.headerOrbSize
      )
      Spacer(minLength: 4)
      Button(action: expand) {
        ProfileAvatar(
          url: profile.avatarURL,
          displayName: profile.displayName,
          size: 100
        )
        .overlay(Circle().stroke(.white.opacity(0.82), lineWidth: 2))
        .nexusDynamicIslandAvatar(progress: avatarCollapseProgress)
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("settings.profile.avatar")
      .accessibilityLabel(ProfileSettingsCopy.text("Развернуть фотографию профиля", "Expand profile photo", locale: locale))
      .accessibilityHint(ProfileSettingsCopy.text("Показывает фотографию на весь заголовок", "Shows the photo across the header", locale: locale))
      Spacer(minLength: 7)
      identity(foreground: .primary, centered: true)
        .padding(.horizontal, ProfileSettingsFigmaMetrics.horizontalInset)
        .padding(.bottom, 12)
        .opacity(identityCollapseOpacity)
    }
  }

  private var headerControls: some View {
    HStack {
      NavigationLink {
        ProfileQRCodeView(store: store)
      } label: {
        SettingsHeaderCircle(systemImage: "qrcode")
      }
      .buttonStyle(NexusLiquidPressStyle())
      .frame(
        width: ProfileSettingsFigmaMetrics.headerOrbSize,
        height: ProfileSettingsFigmaMetrics.headerOrbSize
      )
      .contentShape(Circle())
      .accessibilityLabel(ProfileSettingsCopy.text("QR-код профиля", "Profile QR code", locale: locale))

      Spacer()
      Button(action: edit) {
        SettingsHeaderCircle(text: ProfileSettingsCopy.text("Изм.", "Edit", locale: locale))
      }
      .buttonStyle(NexusLiquidPressStyle())
      .accessibilityLabel(ProfileSettingsCopy.text("Изменить профиль", "Edit profile", locale: locale))
      .accessibilityIdentifier("settings-profile-edit")
    }
    .padding(.horizontal, ProfileSettingsFigmaMetrics.horizontalInset)
  }

  private func identity(
    foreground: Color,
    centered: Bool
  ) -> some View {
    let horizontalAlignment: HorizontalAlignment = centered ? .center : .leading
    let frameAlignment: Alignment = centered ? .center : .leading
    let textAlignment: TextAlignment = centered ? .center : .leading

    return VStack(alignment: horizontalAlignment, spacing: 2) {
      SettingsProfileTitle(
        name: profile.displayName,
        hasPlus: hasPlus,
        foregroundColor: foreground,
        fontSize: 28
      )

      accountIdentity(centered: centered)
      .font(.system(size: 15, weight: .regular))
      .foregroundStyle(foreground.opacity(0.96))
      .allowsTightening(true)
      .multilineTextAlignment(textAlignment)
      .frame(maxWidth: .infinity, alignment: frameAlignment)
    }
    .frame(maxWidth: .infinity, alignment: frameAlignment)
  }

  @ViewBuilder
  private func accountIdentity(centered: Bool) -> some View {
    if centered {
      Text(accountSummary)
        .lineLimit(1)
        .minimumScaleFactor(0.56)
    } else {
      ViewThatFits(in: .horizontal) {
        Text(accountSummary)
          .lineLimit(1)
          .fixedSize(horizontal: true, vertical: false)

        Text(accountSummary)
          .lineLimit(2)
          .minimumScaleFactor(0.72)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }

  private var boundedExpansionProgress: CGFloat {
    min(1, max(0, expansionProgress))
  }

  private var headerControlsOpacity: Double {
    Double(1 - min(1, max(0, compactHeaderProgress)))
  }

  private var identityCollapseOpacity: Double {
    Double(ProfileSettingsFigmaMetrics.scrollingIdentityOpacity(
      avatarCollapseProgress: avatarCollapseProgress
    ))
  }

  private var collapsedHeroContentOpacity: Double {
    Double(ProfileSettingsFigmaMetrics.collapsedHeroContentOpacity(
      expansionProgress: boundedExpansionProgress
    ))
  }

  private var expandedHeroIdentityOpacity: Double {
    Double(ProfileSettingsFigmaMetrics.expandedHeroIdentityOpacity(
      expansionProgress: boundedExpansionProgress
    ))
  }

  private var accountSummary: String {
    [profile.email, profile.username.isEmpty ? "" : "@\(profile.username)"]
      .filter { !$0.isEmpty }
      .joined(separator: "  •  ")
  }

  @ViewBuilder
  private var expandedBackdrop: some View {
    if let url = profile.avatarURL {
      NexusRemoteImage(url: url) { phase in
        if case .success(let image) = phase {
          image.resizable().scaledToFill()
        } else {
          SettingsNexusProfileBackdrop()
        }
      }
    } else {
      SettingsNexusProfileBackdrop()
    }
  }
}

private struct SettingsProfileLoadingHero: View {
  @Environment(\.locale) private var locale
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  let phase: ProfileLoadPhase
  let safeAreaTop: CGFloat
  let retry: () -> Void

  var body: some View {
    SettingsNexusProfileBackdrop()
      .overlay {
        VStack(spacing: 12) {
          Spacer().frame(height: safeAreaTop + 42)
          NexusLogoGlyph(size: 64)
          Group {
            switch phase {
            case .idle, .loading:
              ProgressView().tint(.primary)
              Text(ProfileSettingsCopy.text("Загружаем профиль", "Loading profile", locale: locale))
                .font(.headline)
                .foregroundStyle(.primary)
            case .failed(let message):
              Text(message)
                .font(.footnote)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .padding(.horizontal, 32)
              Button(ProfileSettingsCopy.text("Повторить", "Try again", locale: locale), action: retry)
                .buttonStyle(.borderedProminent)
                .nexusEntrance(offset: 6, delay: 0.05)
            case .loaded:
              Text(ProfileSettingsCopy.text("Профиль недоступен", "Profile unavailable", locale: locale))
                .font(.headline)
                .foregroundStyle(.primary)
            }
          }
          .transition(
            NexusMotion.presentationTransition(reduceMotion: reduceMotion)
          )
          .animation(
            NexusMotion.resolved(.quick, reduceMotion: reduceMotion),
            value: phase
          )
          Spacer(minLength: 10)
        }
      }
  }
}

private struct SettingsNexusProfileBackdrop: View {
  var body: some View { ProfileGroupedBackground() }
}

private struct SettingsProfileTitle: View {
  let name: String
  let hasPlus: Bool
  let foregroundColor: Color
  let fontSize: CGFloat

  var body: some View {
    HStack(spacing: 4) {
      Text(name)
        .lineLimit(1)
      if hasPlus {
        Image(systemName: "star.fill")
          .font(.system(size: fontSize * 0.62, weight: .bold))
          .foregroundStyle(fontSize > 20 ? foregroundColor : NexusColor.electricBlue)
          .accessibilityLabel("Nexus Plus")
      }
    }
    .font(.system(size: fontSize, weight: .medium))
    .foregroundStyle(foregroundColor)
    .minimumScaleFactor(0.72)
  }
}

private struct SettingsHeaderCircle: View {
  let systemImage: String?
  let text: String?
  let lightForeground: Bool

  init(systemImage: String, lightForeground: Bool = false) {
    self.systemImage = systemImage
    self.text = nil
    self.lightForeground = lightForeground
  }

  init(text: String, lightForeground: Bool = false) {
    self.systemImage = nil
    self.text = text
    self.lightForeground = lightForeground
  }

  var body: some View {
    if let systemImage {
      NexusLiquidOrb {
        Image(systemName: systemImage)
          .font(.system(size: 20, weight: .medium))
          .foregroundStyle(lightForeground ? Color.white : Color.primary)
          .frame(
            width: ProfileSettingsFigmaMetrics.headerOrbSize,
            height: ProfileSettingsFigmaMetrics.headerOrbSize
          )
      }
    } else if let text {
      NexusLiquidCapsule {
        Text(text)
          .font(.system(size: 17, weight: .medium))
          .foregroundStyle(lightForeground ? Color.white : Color.primary)
          .lineLimit(1)
          .fixedSize(horizontal: true, vertical: false)
          .padding(.horizontal, 15)
          .frame(
            minWidth: ProfileSettingsFigmaMetrics.headerEditMinimumWidth,
            minHeight: ProfileSettingsFigmaMetrics.headerOrbSize
          )
      }
      .contentShape(Capsule())
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(text)
    }
  }
}

private struct FigmaSettingsGroup<Content: View>: View {
  @Environment(\.colorScheme) private var colorScheme
  let content: Content

  init(@ViewBuilder content: () -> Content) {
    self.content = content()
  }

  var body: some View {
    VStack(spacing: 0) { content }
      .frame(maxWidth: .infinity)
      .background(
        ProfileGroupedPalette.row(colorScheme),
        in: RoundedRectangle(
          cornerRadius: ProfileSettingsFigmaMetrics.cardRadius,
          style: .continuous
        )
      )
      .clipShape(
        RoundedRectangle(
          cornerRadius: ProfileSettingsFigmaMetrics.cardRadius,
          style: .continuous
        )
      )
      .padding(.horizontal, ProfileSettingsFigmaMetrics.horizontalInset)
  }
}

private enum FigmaSettingsIconStyle {
  case plain
  case tile
}

private struct FigmaSettingsRow: View {
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  let title: String
  var value: String? = nil
  let systemImage: String
  let tint: Color
  var iconStyle: FigmaSettingsIconStyle = .tile
  var showsChevron = true
  var showsProgress = false

  var body: some View {
    HStack(spacing: 16) {
      icon
      VStack(alignment: .leading, spacing: 4) {
        Text(title)
          .font(.body)
          .foregroundStyle(.primary)
          .fixedSize(horizontal: false, vertical: true)
        if dynamicTypeSize.isAccessibilitySize, let value, !showsProgress {
          Text(value).font(.subheadline).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      if showsProgress {
        ProgressView().controlSize(.small).tint(NexusColor.loadingIndicator)
      } else if let value, !dynamicTypeSize.isAccessibilitySize {
        Text(value)
          .font(.body)
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .minimumScaleFactor(0.8)
          .contentTransition(.interpolate)
          .animation(NexusMotion.resolved(.quick, reduceMotion: reduceMotion), value: value)
      }

      if showsChevron {
        Image(systemName: "chevron.right")
          .font(.system(size: 15, weight: .semibold))
          .foregroundStyle(.tertiary)
          .accessibilityHidden(true)
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
    .frame(minHeight: ProfileSettingsFigmaMetrics.rowHeight)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
    .accessibilityValue(value ?? "")
  }

  @ViewBuilder
  private var icon: some View {
    switch iconStyle {
    case .plain:
      Image(systemName: systemImage)
        .font(.system(size: 26, weight: .regular))
        .foregroundStyle(tint)
        .frame(width: 30, height: 30)
        .accessibilityHidden(true)
    case .tile:
      Image(systemName: systemImage)
        .font(.system(size: 16, weight: .semibold))
        .foregroundStyle(.white)
        .frame(width: 30, height: 30)
        .background(
          LinearGradient(
            colors: [tint.opacity(0.82), tint],
            startPoint: .top,
            endPoint: .bottom
          ),
          in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
        .accessibilityHidden(true)
    }
  }
}

private struct FigmaSettingsSeparator: View {
  var leading: CGFloat = 61

  var body: some View {
    Rectangle()
      .fill(settingsSeparator)
      .frame(height: 0.5)
      .padding(.leading, leading)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
  }
}

struct NexusOwnProfileDetailsView: View {
  @Environment(\.locale) private var locale
  @Bindable var store: ProfileStore
  let edit: () -> Void

  var body: some View {
    List {
      if let profile = store.profile {
        Section {
          HStack(spacing: 16) {
            ProfileAvatar(
              url: profile.avatarURL,
              displayName: profile.displayName,
              size: 72
            )
            VStack(alignment: .leading, spacing: 3) {
              Text(profile.displayName).font(.headline)
              Text("@\(profile.username)").foregroundStyle(.secondary)
              if let status = profile.status, !status.isEmpty {
                Text(status).font(.footnote).foregroundStyle(NexusColor.electricBlue)
              }
            }
          }
          .padding(.vertical, 6)

          if let bio = profile.bio, !bio.isEmpty {
            Text(bio).fixedSize(horizontal: false, vertical: true)
          }
          if !profile.email.isEmpty {
            LabeledContent(ProfileSettingsCopy.text("Почта", "Email", locale: locale), value: profile.email)
          }
        }

        Section(ProfileSettingsCopy.text("Фото профиля", "Profile photo", locale: locale)) {
          if store.profilePhotos.isEmpty {
            switch store.photoPhase {
            case .idle, .loading:
              HStack { ProgressView().tint(NexusColor.loadingIndicator); Text(ProfileSettingsCopy.text("Загружаем фотографии…", "Loading photos…", locale: locale)) }
            case .failed(let message):
              Text(message).foregroundStyle(.secondary)
            case .loaded:
              Text(ProfileSettingsCopy.text("Других фотографий пока нет", "No other photos yet", locale: locale)).foregroundStyle(.secondary)
            }
          } else {
            ScrollView(.horizontal) {
              HStack(spacing: 12) {
                ForEach(store.profilePhotos) { photo in
                  ProfileHistoryPhoto(
                    photo: photo,
                    isBusy: store.isProfileMutationRunning,
                    makeCurrent: { store.setCurrentPhoto(photo) },
                    delete: { store.deletePhoto(photo) }
                  )
                }
              }
            }
            .scrollIndicators(.hidden)
          }
        }

        Section {
          NavigationLink(ProfileSettingsCopy.text("QR-код профиля", "Profile QR code", locale: locale)) {
            ProfileQRCodeView(store: store)
          }
          NavigationLink(ProfileSettingsCopy.text("Подписка Nexus", "Nexus subscription", locale: locale)) {
            ProfileSubscriptionsView(store: store)
          }
          Button(ProfileSettingsCopy.text("Изменить профиль", "Edit profile", locale: locale), action: edit)
        }
      }
    }
    .profileGroupedListStyle()
    .navigationTitle(ProfileSettingsCopy.text("Мой профиль", "My profile", locale: locale))
    .profileCompactNavigationTitle()
    .task {
      if store.photoPhase == .idle { store.loadProfilePhotos() }
    }
  }
}

private struct ProfileHistoryPhoto: View {
  @Environment(\.locale) private var locale
  let photo: ProfilePhoto
  let isBusy: Bool
  let makeCurrent: () -> Void
  let delete: () -> Void

  var body: some View {
    Menu {
      if !photo.isCurrent {
        Button(ProfileSettingsCopy.text("Сделать основной", "Set as profile photo", locale: locale), action: makeCurrent)
      }
      Button(ProfileSettingsCopy.text("Удалить", "Delete", locale: locale), role: .destructive, action: delete)
    } label: {
      NexusRemoteImage(
        url: photo.avatarURL,
        targetSize: CGSize(width: 82, height: 82)
      ) { phase in
        if case .success(let image) = phase {
          image.resizable().scaledToFill()
        } else {
          RoundedRectangle(cornerRadius: 16)
            .fill(Color.secondary.opacity(0.15))
            .overlay { Image(systemName: "photo") }
        }
      }
      .frame(width: 82, height: 82)
      .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
      .overlay(alignment: .bottomTrailing) {
        if photo.isCurrent {
          Image(systemName: "checkmark.circle.fill")
            .foregroundStyle(NexusColor.electricBlue, .white)
            .padding(5)
        }
      }
    }
    .disabled(isBusy)
    .accessibilityLabel(photo.isCurrent ? ProfileSettingsCopy.text("Текущее фото профиля", "Current profile photo", locale: locale) : ProfileSettingsCopy.text("Фото профиля", "Profile photo", locale: locale))
  }
}

private struct SettingsScrollOffsetPreferenceKey: PreferenceKey {
  static let defaultValue: CGFloat = 0
  static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
    value = nextValue()
  }
}

private struct SettingsHeroScrollSettleModifier: ViewModifier {
  let enabled: Bool
  let settle: () -> Void

  @ViewBuilder
  func body(content: Content) -> some View {
    #if os(iOS)
      if #available(iOS 18.0, *) {
        content.onScrollPhaseChange { oldPhase, newPhase in
          guard enabled,
            oldPhase == .interacting,
            newPhase != .interacting
          else { return }
          settle()
        }
      } else {
        legacyBody(content)
      }
    #else
      legacyBody(content)
    #endif
  }

  private func legacyBody(_ content: Content) -> some View {
    content.simultaneousGesture(
      DragGesture(minimumDistance: 4)
        .onEnded { _ in
          guard enabled else { return }
          settle()
        }
    )
  }
}

private struct SettingsHeroCollapseAccessibilityModifier: ViewModifier {
  @Environment(\.locale) private var locale
  let enabled: Bool
  let collapse: () -> Void

  @ViewBuilder
  func body(content: Content) -> some View {
    if enabled {
      content.accessibilityAction(
        named: Text(ProfileSettingsCopy.text("Свернуть фотографию профиля", "Collapse profile photo", locale: locale)),
        collapse
      )
    } else {
      content
    }
  }
}

private struct SettingsRowPressedStyle: ButtonStyle {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .background(configuration.isPressed ? Color.primary.opacity(0.06) : .clear)
      .scaleEffect(
        reduceMotion || !configuration.isPressed ? 1 : 0.985,
        anchor: .center
      )
      .animation(
        reduceMotion ? nil : NexusMotion.quick,
        value: configuration.isPressed
      )
  }
}

extension View {
  fileprivate func settingsRowButtonStyle() -> some View {
    buttonStyle(SettingsRowPressedStyle())
  }

  @ViewBuilder
  fileprivate func profileSettingsHideNavigationBar() -> some View {
    #if os(iOS)
      toolbar(.hidden, for: .navigationBar)
    #else
      self
    #endif
  }
}

private var settingsBackground: Color {
  #if canImport(UIKit)
    Color(uiColor: .systemGroupedBackground)
  #elseif canImport(AppKit)
    Color(nsColor: .windowBackgroundColor)
  #else
    Color.primary.opacity(0.04)
  #endif
}

private var settingsCardBackground: Color {
  #if canImport(UIKit)
    Color(uiColor: .secondarySystemGroupedBackground)
  #elseif canImport(AppKit)
    Color(nsColor: .controlBackgroundColor)
  #else
    Color.primary.opacity(0.07)
  #endif
}

private var settingsSeparator: Color {
  #if canImport(UIKit)
    Color(uiColor: .separator).opacity(0.55)
  #elseif canImport(AppKit)
    Color(nsColor: .separatorColor).opacity(0.55)
  #else
    Color.primary.opacity(0.12)
  #endif
}
