import NexusDesignSystem
import NexusDomain
import NexusMascot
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
}

struct NexusFigmaSettingsHome<Footer: View>: View {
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
        settingsBackground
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
        .onPreferenceChange(SettingsScrollOffsetPreferenceKey.self) { minY in
          let contentOffset = -minY
          scrollOffset = max(0, contentOffset)
          updateHeroExpansion(for: contentOffset)
        }
        .modifier(
          SettingsHeroScrollSettleModifier(
            enabled: !dynamicTypeSize.isAccessibilitySize,
            settle: settleHeroExpansion
          )
        )

        if let profile = store.profile {
          compactHeader(profile, safeAreaTop: geometry.safeAreaInsets.top)
            .opacity(compactHeaderOpacity)
            .allowsHitTesting(compactHeaderOpacity > 0.92)
            .accessibilityHidden(compactHeaderOpacity <= 0.92)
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
        safeAreaTop: safeAreaTop,
        edit: { showsEditor = true },
        expand: expandHero,
        collapse: collapseHero
      )
      .frame(height: heroHeight)
      .transition(
        NexusMotion.presentationTransition(reduceMotion: reduceMotion)
      )
      .accessibilityIdentifier("settings.profile.hero")
    } else {
      SettingsProfileLoadingHero(
        phase: store.profilePhase,
        safeAreaTop: safeAreaTop,
        retry: store.loadProfile
      )
      .frame(height: ProfileSettingsFigmaMetrics.regularHeroHeight)
      .transition(
        NexusMotion.presentationTransition(reduceMotion: reduceMotion)
      )
    }
  }

  private var settingsContent: some View {
    LazyVStack(spacing: ProfileSettingsFigmaMetrics.groupSpacing) {
      messageNotice
      statusAndPhotoGroup
      ownProfileGroup
      accountToolsGroup
      preferencesGroup
      subscriptionGroup
      mascotGroup

      footer
        .padding(.horizontal, ProfileSettingsFigmaMetrics.horizontalInset)
    }
    .padding(.top, ProfileSettingsFigmaMetrics.firstGroupTopInset)
  }

  private var statusAndPhotoGroup: some View {
    let isBusy = store.isProfileMutationRunning
    return FigmaSettingsGroup {
      Button {
        store.clearMessages()
        showsAvatarPicker = true
      } label: {
        FigmaSettingsRow(
          title: "Изменить фото профиля",
          systemImage: "camera",
          tint: NexusColor.electricBlue,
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
          title: "Мой профиль",
          systemImage: "person.crop.circle.fill",
          tint: Color(red: 1.0, green: 0.19, blue: 0.36)
        )
      }
      .settingsRowButtonStyle()
    }
  }

  private var accountToolsGroup: some View {
    FigmaSettingsGroup {
      if let openRecentCalls {
        Button(action: openRecentCalls) {
          FigmaSettingsRow(
            title: "Недавние звонки",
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
          title: "Устройства",
          value: sessionsValue,
          systemImage: "rectangle.stack.fill",
          tint: Color(red: 1.0, green: 0.58, blue: 0.14)
        )
      }
      .settingsRowButtonStyle()
    }
  }

  private var preferencesGroup: some View {
    FigmaSettingsGroup {
      if let notificationSettingsStore {
        NavigationLink {
          NotificationSettingsView(store: notificationSettingsStore)
        } label: {
          FigmaSettingsRow(
            title: "Уведомления и звуки",
            systemImage: "bell.fill",
            tint: Color(red: 1.0, green: 0.20, blue: 0.28)
          )
        }
        .settingsRowButtonStyle()
        FigmaSettingsSeparator()
      }

      NavigationLink {
        PrivacySettingsView(store: store)
      } label: {
        FigmaSettingsRow(
          title: "Конфиденциальность",
          systemImage: "lock.fill",
          tint: Color(red: 0.64, green: 0.65, blue: 0.69)
        )
      }
      .settingsRowButtonStyle()
      FigmaSettingsSeparator()

      NavigationLink {
        ProfileDataSettingsView(store: store)
      } label: {
        FigmaSettingsRow(
          title: "Данные и память",
          systemImage: "externaldrive.fill",
          tint: Color(red: 0.22, green: 0.82, blue: 0.38)
        )
      }
      .settingsRowButtonStyle()
      FigmaSettingsSeparator()

      NavigationLink {
        ProfileAppearanceView(store: store)
      } label: {
        FigmaSettingsRow(
          title: "Оформление",
          value: store.localPreferences.appearance.title,
          systemImage: "circle.lefthalf.filled",
          tint: Color(red: 0.17, green: 0.64, blue: 0.98)
        )
      }
      .settingsRowButtonStyle()
      FigmaSettingsSeparator()

      NavigationLink {
        ProfileLanguageView(store: store)
      } label: {
        FigmaSettingsRow(
          title: "Язык",
          value: store.localPreferences.language.title,
          systemImage: "globe",
          tint: Color(red: 0.67, green: 0.29, blue: 0.92)
        )
      }
      .settingsRowButtonStyle()
    }
  }

  private var subscriptionGroup: some View {
    FigmaSettingsGroup {
      NavigationLink {
        ProfileSubscriptionsView(store: store)
      } label: {
        FigmaSettingsRow(
          title: "Nexus Plus",
          value: subscriptionValue,
          systemImage: "star.fill",
          tint: Color(red: 0.50, green: 0.42, blue: 0.96)
        )
      }
      .settingsRowButtonStyle()
    }
  }

  private var mascotGroup: some View {
    FigmaSettingsGroup {
      NavigationLink {
        NexiAboutView()
      } label: {
        FigmaSettingsRow(
          title: "Nexi",
          value: "Маскот NexusChat",
          systemImage: "pawprint.fill",
          tint: NexusColor.cyan
        )
      }
      .settingsRowButtonStyle()
      .accessibilityIdentifier("settings.nexi.about")
    }
  }

  @ViewBuilder
  private var messageNotice: some View {
    if let error = store.errorMessage {
      SettingsNoticeBar(
        message: error,
        tint: NexusColor.danger,
        systemImage: "exclamationmark.triangle.fill",
        dismiss: store.clearMessages
      )
      .nexusEntrance(offset: -8)
    } else if let notice = store.noticeMessage {
      SettingsNoticeBar(
        message: notice,
        tint: NexusColor.success,
        systemImage: "checkmark.circle.fill",
        dismiss: store.clearMessages
      )
      .nexusEntrance(offset: -8)
    }
  }

  private func compactHeader(
    _ profile: UserProfile,
    safeAreaTop: CGFloat
  ) -> some View {
    VStack(spacing: 0) {
      Color.clear.frame(height: safeAreaTop)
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
        .accessibilityLabel("QR-код профиля")

        Spacer(minLength: 0)
        SettingsProfileTitle(
          name: profile.displayName,
          hasPlus: store.entitlements?.hasPlus == true,
          foregroundColor: .primary,
          fontSize: 17
        )
        Spacer(minLength: 0)

        Button { showsEditor = true } label: {
          SettingsHeaderCircle(text: "Изм.")
        }
        .buttonStyle(NexusLiquidPressStyle())
        .disabled(store.isProfileMutationRunning)
      }
      .padding(.horizontal, 12)
      .frame(height: ProfileSettingsFigmaMetrics.compactToolbarHeight)
    }
    .frame(height: safeAreaTop + ProfileSettingsFigmaMetrics.compactToolbarHeight)
    .background(.ultraThinMaterial)
    .overlay(alignment: .bottom) {
      Rectangle().fill(settingsSeparator).frame(height: 0.5)
    }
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
    let threshold = ProfileSettingsFigmaMetrics.compactThreshold(
      heroHeight: heroHeight
    )
    if reduceMotion {
      return scrollOffset >= threshold ? 1 : 0
    }
    return min(1, max(0, Double((scrollOffset - threshold + 20) / 20)))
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
    return entitlements.plan == .free ? nil : entitlements.plan.title
  }

  @MainActor
  private func refreshAll() async {
    store.loadProfile()
    store.loadProfilePhotos()
    store.loadEntitlements()
    store.loadSessions()
    await store.waitForProfileOperation()
    await store.waitForPhotoOperation()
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

private struct NexiAboutView: View {
  var body: some View {
    ScrollView {
      VStack(spacing: NexusSpacing.lg) {
        NexiView(
          mood: .greeting,
          size: 212,
          accessibilityLabel: "Nexi, маскот NexusChat"
        )
        .nexusEntrance(offset: 10)

        VStack(spacing: NexusSpacing.xs) {
          Text("Привет, я Nexi")
            .font(.largeTitle.bold())
            .multilineTextAlignment(.center)

          Text("Лисёнок и маскот NexusChat")
            .font(.headline)
            .foregroundStyle(NexusColor.electricBlue)
        }

        NexusLiquidPanel(cornerRadius: 24) {
          VStack(alignment: .leading, spacing: NexusSpacing.md) {
            NexiAboutRow(
              systemImage: "sparkles",
              title: "Помогаю по делу",
              message:
                "Появляюсь в пустых и обучающих состояниях, не отвлекая от переписки."
            )

            Divider()

            NexiAboutRow(
              systemImage: "figure.roll",
              title: "Уважаю ваши настройки",
              message:
                "Движение автоматически становится статичным при включённом уменьшении анимации или энергосбережении."
            )

            Divider()

            NexiAboutRow(
              systemImage: "lock.shield.fill",
              title: "Живу на устройстве",
              message:
                "Базовые образы и реакции Nexi входят в приложение и не требуют отдельного подключения к серверу."
            )
          }
          .padding(NexusSpacing.lg)
        }
      }
      .frame(maxWidth: 520)
      .frame(maxWidth: .infinity)
      .padding(.horizontal, NexusSpacing.md)
      .padding(.top, NexusSpacing.lg)
      .padding(.bottom, 112)
    }
    .background(Color.primary.opacity(0.025).ignoresSafeArea())
    .navigationTitle("О Nexi")
    #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
    #endif
    .accessibilityIdentifier("nexi.about.screen")
  }
}

private struct NexiAboutRow: View {
  let systemImage: String
  let title: String
  let message: String

  var body: some View {
    HStack(alignment: .top, spacing: NexusSpacing.sm) {
      Image(systemName: systemImage)
        .font(.system(size: 18, weight: .semibold))
        .foregroundStyle(NexusColor.electricBlue)
        .frame(width: 28, height: 28)
        .accessibilityHidden(true)

      VStack(alignment: .leading, spacing: NexusSpacing.xxs) {
        Text(title)
          .font(.headline)
        Text(message)
          .font(.subheadline)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .accessibilityElement(children: .combine)
  }
}

private struct SettingsProfileHero: View {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Bindable var store: ProfileStore
  let profile: UserProfile
  let hasPlus: Bool
  let expansionProgress: CGFloat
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
          .opacity(1 - boundedExpansionProgress)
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
        .opacity(boundedExpansionProgress)
        .offset(
          y: reduceMotion ? 0 : 12 * (1 - boundedExpansionProgress)
        )
        .allowsHitTesting(false)
        .accessibilityHidden(boundedExpansionProgress < 0.5)

        headerControls
          .padding(.top, safeAreaTop)
          .frame(maxHeight: .infinity, alignment: .top)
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
          size: 104
        )
        .overlay(Circle().stroke(.white.opacity(0.82), lineWidth: 2))
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Развернуть фотографию профиля")
      .accessibilityHint("Показывает фотографию на весь заголовок")
      Spacer(minLength: 7)
      identity(foreground: .white, centered: true)
        .padding(.horizontal, ProfileSettingsFigmaMetrics.horizontalInset)
        .padding(.bottom, 12)
    }
  }

  private var headerControls: some View {
    HStack {
      NavigationLink {
        ProfileQRCodeView(store: store)
      } label: {
        SettingsHeaderCircle(systemImage: "qrcode", lightForeground: true)
      }
      .buttonStyle(NexusLiquidPressStyle())
      .frame(
        width: ProfileSettingsFigmaMetrics.headerOrbSize,
        height: ProfileSettingsFigmaMetrics.headerOrbSize
      )
      .contentShape(Circle())
      .accessibilityLabel("QR-код профиля")

      Spacer()
      Button(action: edit) {
        SettingsHeaderCircle(text: "Изм.", lightForeground: true)
      }
      .buttonStyle(NexusLiquidPressStyle())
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
      .font(.system(size: 15, weight: .medium))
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
              ProgressView().tint(.white)
              Text("Загружаем профиль")
                .font(.headline)
                .foregroundStyle(.white)
            case .failed(let message):
              Text(message)
                .font(.footnote)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .padding(.horizontal, 32)
              Button("Повторить", action: retry)
                .buttonStyle(.borderedProminent)
                .nexusEntrance(offset: 6, delay: 0.05)
            case .loaded:
              Text("Профиль недоступен")
                .font(.headline)
                .foregroundStyle(.white)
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
  var body: some View {
    ZStack {
      LinearGradient(
        colors: [
          Color(red: 0.19, green: 0.62, blue: 0.88),
          Color(red: 0.30, green: 0.50, blue: 0.88),
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
      )
      VStack(spacing: 20) {
        ForEach(0..<4, id: \.self) { row in
          HStack(spacing: 34) {
            ForEach(0..<6, id: \.self) { _ in
              NexusLogoGlyph(
                size: 22,
                tint: .black.opacity(0.10)
              )
            }
          }
          .offset(x: row.isMultiple(of: 2) ? -12 : 18)
        }
      }
      .rotationEffect(.degrees(-5))
      .accessibilityHidden(true)
    }
  }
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
    .font(.system(size: fontSize, weight: .bold))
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
    }
  }
}

private struct FigmaSettingsGroup<Content: View>: View {
  let content: Content

  init(@ViewBuilder content: () -> Content) {
    self.content = content()
  }

  var body: some View {
    VStack(spacing: 0) { content }
      .frame(maxWidth: .infinity)
      .background(
        settingsCardBackground,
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
    HStack(spacing: iconStyle == .plain ? 18 : 16) {
      icon
      Text(title)
        .font(.system(size: 17, weight: .regular))
        .foregroundStyle(.primary)
        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
        .frame(maxWidth: .infinity, alignment: .leading)

      if showsProgress {
        ProgressView().controlSize(.small)
      } else if let value {
        Text(value)
          .font(.system(size: 17, weight: .regular))
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .minimumScaleFactor(0.8)
          .contentTransition(.interpolate)
          .animation(
            NexusMotion.resolved(.quick, reduceMotion: reduceMotion),
            value: value
          )
      }

      if showsChevron {
        Image(systemName: "chevron.right")
          .font(.system(size: 15, weight: .semibold))
          .foregroundStyle(.tertiary)
          .accessibilityHidden(true)
      }
    }
    .padding(.horizontal, iconStyle == .plain ? 16 : 12)
    .frame(
      minHeight: ProfileSettingsFigmaMetrics.rowHeight,
      maxHeight: dynamicTypeSize.isAccessibilitySize ? nil : ProfileSettingsFigmaMetrics.rowHeight
    )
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
        .frame(width: 40, height: 36)
        .accessibilityHidden(true)
    case .tile:
      Image(systemName: systemImage)
        .font(.system(size: 16, weight: .semibold))
        .foregroundStyle(.white)
        .frame(width: 32, height: 32)
        .background(
          LinearGradient(
            colors: [tint.opacity(0.82), tint],
            startPoint: .top,
            endPoint: .bottom
          ),
          in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
        .accessibilityHidden(true)
    }
  }
}

private struct FigmaSettingsSeparator: View {
  var leading: CGFloat = 62

  var body: some View {
    Rectangle()
      .fill(settingsSeparator)
      .frame(height: 0.5)
      .padding(.leading, leading)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
  }
}

private struct SettingsNoticeBar: View {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  let message: String
  let tint: Color
  let systemImage: String
  let dismiss: () -> Void

  var body: some View {
    Button(action: dismiss) {
      HStack(spacing: 10) {
        Image(systemName: systemImage)
          .foregroundStyle(tint)
          .contentTransition(
            reduceMotion ? .identity : .symbolEffect(.replace)
          )
        Text(message)
          .font(.footnote)
          .foregroundStyle(.primary)
          .multilineTextAlignment(.leading)
          .contentTransition(.interpolate)
        Spacer(minLength: 0)
        Image(systemName: "xmark")
          .font(.caption.bold())
          .foregroundStyle(.secondary)
      }
      .padding(12)
      .background(settingsCardBackground, in: RoundedRectangle(cornerRadius: 18))
      .padding(.horizontal, ProfileSettingsFigmaMetrics.horizontalInset)
      .animation(
        NexusMotion.resolved(.quick, reduceMotion: reduceMotion),
        value: message
      )
      .animation(
        NexusMotion.resolved(.quick, reduceMotion: reduceMotion),
        value: systemImage
      )
    }
    .buttonStyle(.plain)
    .accessibilityHint("Закрыть уведомление")
  }
}

private struct NexusOwnProfileDetailsView: View {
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
            LabeledContent("Почта", value: profile.email)
          }
        }

        Section("Фото профиля") {
          if store.profilePhotos.isEmpty {
            switch store.photoPhase {
            case .idle, .loading:
              HStack { ProgressView(); Text("Загружаем фотографии…") }
            case .failed(let message):
              Text(message).foregroundStyle(.secondary)
            case .loaded:
              Text("Других фотографий пока нет").foregroundStyle(.secondary)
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
          NavigationLink("QR-код профиля") {
            ProfileQRCodeView(store: store)
          }
          NavigationLink("Подписка Nexus") {
            ProfileSubscriptionsView(store: store)
          }
          Button("Изменить профиль", action: edit)
        }
      }
    }
    .profileGroupedListStyle()
    .navigationTitle("Мой профиль")
    .profileCompactNavigationTitle()
    .task {
      if store.photoPhase == .idle { store.loadProfilePhotos() }
    }
  }
}

private struct ProfileHistoryPhoto: View {
  let photo: ProfilePhoto
  let isBusy: Bool
  let makeCurrent: () -> Void
  let delete: () -> Void

  var body: some View {
    Menu {
      if !photo.isCurrent {
        Button("Сделать основной", action: makeCurrent)
      }
      Button("Удалить", role: .destructive, action: delete)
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
    .accessibilityLabel(photo.isCurrent ? "Текущее фото профиля" : "Фото профиля")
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
  let enabled: Bool
  let collapse: () -> Void

  @ViewBuilder
  func body(content: Content) -> some View {
    if enabled {
      content.accessibilityAction(
        named: Text("Свернуть фотографию профиля"),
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
