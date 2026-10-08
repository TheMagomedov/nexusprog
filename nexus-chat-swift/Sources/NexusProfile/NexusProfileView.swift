import NexusDesignSystem
import NexusDomain
import NexusSettings
import Observation
import SwiftUI

#if canImport(PhotosUI)
  import PhotosUI
  import UniformTypeIdentifiers
#endif

public struct NexusProfileView<Footer: View>: View {
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @Bindable private var store: ProfileStore
  @State private var showsEditor = false
  private let notificationSettingsStore: NotificationSettingsStore?
  private let openRecentCalls: (() -> Void)?
  private let footer: Footer

  #if canImport(PhotosUI)
    @State private var avatarSelection: PhotosPickerItem?
  #endif

  public init(
    store: ProfileStore,
    notificationSettingsStore: NotificationSettingsStore? = nil,
    openRecentCalls: (() -> Void)? = nil,
    @ViewBuilder footer: () -> Footer
  ) {
    self.store = store
    self.notificationSettingsStore = notificationSettingsStore
    self.openRecentCalls = openRecentCalls
    self.footer = footer()
  }

  public var body: some View {
    NexusFigmaSettingsHome(
      store: store,
      notificationSettingsStore: notificationSettingsStore,
      openRecentCalls: openRecentCalls,
      footer: { footer }
    )
  }

  @ViewBuilder
  private var profileContent: some View {
    switch store.profilePhase {
    case .idle, .loading:
      ProfileStatusPanel(
        title: "Загружаем профиль",
        message: "Получаем актуальные данные с сервера",
        systemImage: "person.crop.circle",
        showsProgress: true
      )
    case .failed(let message):
      ProfileStatusPanel(
        title: "Профиль недоступен",
        message: message,
        systemImage: "person.crop.circle.badge.exclamationmark",
        retry: {
          store.refreshProfile()
        }
      )
    case .loaded:
      if let profile = store.profile {
        profileHeader(profile)
      } else {
        ProfileStatusPanel(
          title: "Профиль недоступен",
          message: "Сервер не вернул пользователя",
          systemImage: "person.crop.circle.badge.exclamationmark",
          retry: {
            store.refreshProfile()
          }
        )
      }
    }
  }

  private func profileHeader(_ profile: UserProfile) -> some View {
    VStack(spacing: 0) {
      ZStack {
        ProfileHeroBackdrop(profile: profile)
        LinearGradient(
          colors: [.black.opacity(0.03), .black.opacity(0.72)],
          startPoint: .top,
          endPoint: .bottom
        )

        VStack(spacing: 0) {
          HStack {
            NavigationLink {
              ProfileQRCodeView(store: store)
            } label: {
              Image(systemName: "qrcode")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(.ultraThinMaterial, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("QR-код профиля")

            Spacer()

            Button {
              showsEditor = true
            } label: {
              Text("Изм.")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .frame(height: 44)
                .background(.ultraThinMaterial, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(store.isProfileMutationRunning)
            .accessibilityLabel("Изменить профиль")
          }

          Spacer(minLength: 16)

          HStack(alignment: .bottom, spacing: 14) {
            editableAvatar(profile)
            VStack(alignment: .leading, spacing: 3) {
              Text(profile.displayName)
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(2)
              Text("@\(profile.username)")
                .font(.system(size: 15))
                .foregroundStyle(.white.opacity(0.82))
              Text(profile.isOnline ? "в сети" : "не в сети")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(
                  profile.isOnline ? NexusColor.cyan : .white.opacity(0.7)
                )
            }
            .frame(maxWidth: .infinity, alignment: .leading)
          }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
      }
      .frame(height: dynamicTypeSize.isAccessibilitySize ? 248 : 210)
      .clipped()

      profileQuickActionLayout {
        NavigationLink {
          ProfileQRCodeView(store: store)
        } label: {
          ProfileQuickAction(title: "QR-код", systemImage: "qrcode")
        }
        .buttonStyle(.plain)

        Button {
          showsEditor = true
        } label: {
          ProfileQuickAction(title: "Изменить", systemImage: "pencil")
        }
        .buttonStyle(.plain)

        if store.entitlements != nil {
          NavigationLink {
            ProfileSubscriptionsView(store: store)
          } label: {
            ProfileQuickAction(
              title: subscriptionValue,
              systemImage: "sparkles"
            )
          }
          .buttonStyle(.plain)
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 10)

      if let status = profile.status, !status.isEmpty {
        Label(status, systemImage: "face.smiling")
          .font(.subheadline)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      if let bio = profile.bio, !bio.isEmpty {
        Text(bio)
          .font(.subheadline)
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, alignment: .leading)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .padding(.bottom, NexusSpacing.xs)
    .listRowInsets(EdgeInsets())
    .listRowBackground(Color.clear)
    .listRowSeparator(.hidden)
    .accessibilityElement(children: .contain)
  }

  private var profileIdentityLayout: AnyLayout {
    if dynamicTypeSize.isAccessibilitySize {
      return AnyLayout(
        VStackLayout(
          alignment: .leading,
          spacing: NexusSpacing.md
        ))
    }
    return AnyLayout(
      HStackLayout(
        alignment: .center,
        spacing: NexusSpacing.md
      ))
  }

  private var profileQuickActionLayout: AnyLayout {
    if dynamicTypeSize.isAccessibilitySize {
      return AnyLayout(VStackLayout(spacing: NexusSpacing.xs))
    }
    return AnyLayout(HStackLayout(spacing: NexusSpacing.xs))
  }

  @ViewBuilder
  private func editableAvatar(_ profile: UserProfile) -> some View {
    let avatarSize: CGFloat = dynamicTypeSize.isAccessibilitySize ? 88 : 82
    #if canImport(PhotosUI)
      let isBusy = store.isProfileMutationRunning
      PhotosPicker(selection: $avatarSelection, matching: .images) {
        ProfileHeroAvatar(
          profile: profile,
          size: avatarSize,
          showsCamera: true,
          isBusy: isBusy
        )
      }
      .buttonStyle(.plain)
      .disabled(isBusy)
      .onChange(of: avatarSelection) { _, item in
        guard let item else { return }
        Task { await importAvatar(item) }
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("Изменить фото профиля")
      .accessibilityHint("Открывает системный выбор фотографий")
    #else
      ProfileHeroAvatar(profile: profile, size: avatarSize)
    #endif
  }

  @ViewBuilder
  private var photoHistory: some View {
    Section("Фото профиля") {
      if !store.profilePhotos.isEmpty {
        ScrollView(.horizontal) {
          HStack(spacing: NexusSpacing.md) {
            ForEach(store.profilePhotos) { photo in
              ProfilePhotoMenu(
                photo: photo,
                isBusy: store.isProfileMutationRunning,
                makeCurrent: { store.setCurrentPhoto(photo) },
                delete: { store.deletePhoto(photo) }
              )
            }
            if store.photoPhase == .loading {
              ProgressView().tint(NexusColor.loadingIndicator)
                .controlSize(.small)
                .accessibilityLabel("Обновляем историю фото")
            }
          }
        }
        .scrollIndicators(.hidden)
        if case .failed(let message) = store.photoPhase {
          ProfileInlineNotice(
            message: "Не удалось обновить историю: \(message)",
            tint: NexusColor.warning,
            systemImage: "arrow.clockwise.circle"
          )
        }
      } else {
        switch store.photoPhase {
        case .idle, .loading:
          HStack(spacing: NexusSpacing.sm) {
            ProgressView().tint(NexusColor.loadingIndicator).controlSize(.small)
            Text("Обновляем историю фото…")
              .font(.subheadline)
              .foregroundStyle(.secondary)
            Spacer(minLength: 0)
          }
        case .failed(let message):
          ProfileInlineNotice(
            message: "История фото недоступна: \(message)",
            tint: NexusColor.warning,
            systemImage: "photo.on.rectangle.angled"
          )
        case .loaded:
          ProfileInlineNotice(
            message: "Других фотографий профиля пока нет",
            tint: NexusColor.cyan,
            systemImage: "photo"
          )
        }
      }
    }
  }

  private var accountPanel: some View {
    Section("Аккаунт и безопасность") {
      NavigationLink {
        ProfileSubscriptionsView(store: store)
      } label: {
        ProfileSettingsRow(
          title: "Подписки Nexus",
          subtitle: "Права и лимиты подтверждаются сервером",
          value: subscriptionValue,
          systemImage: "sparkles",
          tint: NexusColor.violet,
          showsChevron: false
        )
      }
      NavigationLink {
        ActiveSessionsView(store: store)
      } label: {
        ProfileSettingsRow(
          title: "Устройства",
          subtitle: "Активные сессии и отзыв доступа",
          systemImage: "laptopcomputer.and.iphone",
          tint: NexusColor.cyan,
          showsChevron: false
        )
      }
      NavigationLink {
        ProfileQRCodeView(store: store)
      } label: {
        ProfileSettingsRow(
          title: "QR-код профиля",
          subtitle: "Ссылка, подтверждённая сервером Nexus",
          systemImage: "qrcode",
          tint: NexusColor.electricBlue,
          showsChevron: false
        )
      }
    }
    .buttonStyle(.plain)
  }

  private var settingsPanel: some View {
    Section("Настройки Nexus") {
      if let notificationSettingsStore {
        NavigationLink {
          NotificationSettingsView(
            store: notificationSettingsStore
          )
        } label: {
          ProfileSettingsRow(
            title: "Уведомления и звуки",
            subtitle: "Сообщения, звонки и упоминания",
            systemImage: "bell.badge.fill",
            tint: NexusColor.danger,
            showsChevron: false
          )
        }
      }
      NavigationLink {
        PrivacySettingsView(store: store)
      } label: {
        ProfileSettingsRow(
          title: "Конфиденциальность",
          subtitle: "Видимость, звонки и блокировки",
          systemImage: "hand.raised.fill",
          tint: NexusColor.violet,
          showsChevron: false
        )
      }
      NavigationLink {
        ProfileDataSettingsView(store: store)
      } label: {
        ProfileSettingsRow(
          title: "Данные и память",
          subtitle: "Кэш, файлы и локальное хранилище",
          systemImage: "internaldrive.fill",
          tint: NexusColor.cyan,
          showsChevron: false
        )
      }
      NavigationLink {
        ProfileAppearanceView(store: store)
      } label: {
        ProfileSettingsRow(
          title: "Оформление",
          subtitle: "Тема интерфейса",
          value: store.localPreferences.appearance.title,
          systemImage: "circle.lefthalf.filled",
          tint: NexusColor.electricBlue,
          showsChevron: false
        )
      }
      NavigationLink {
        ProfileLanguageView(store: store)
      } label: {
        ProfileSettingsRow(
          title: "Язык",
          subtitle: "Язык интерфейса",
          value: store.localPreferences.language.title,
          systemImage: "globe",
          tint: NexusColor.success,
          showsChevron: false
        )
      }
    }
    .buttonStyle(.plain)
  }

  private var subscriptionValue: String {
    if let entitlements = store.entitlements {
      return entitlements.plan.title
    }
    switch store.entitlementsPhase {
    case .idle, .loading: return "Проверяем…"
    case .loaded: return "Загружено"
    case .failed: return "Недоступно"
    }
  }

  private var rowDivider: some View {
    Divider()
      .overlay(NexusColor.separator)
      .padding(.leading, 52)
  }

  @ViewBuilder
  private var messageBanner: some View {
    if let error = store.errorMessage {
      ProfileMessageBanner(
        message: error,
        tint: NexusColor.danger,
        systemImage: "exclamationmark.triangle.fill",
        dismiss: store.clearMessages
      )
      .listRowBackground(Color.clear)
      .listRowSeparator(.hidden)
    } else if let notice = store.noticeMessage {
      ProfileMessageBanner(
        message: notice,
        tint: NexusColor.success,
        systemImage: "checkmark.circle.fill",
        dismiss: store.clearMessages
      )
      .listRowBackground(Color.clear)
      .listRowSeparator(.hidden)
    }
  }

  #if canImport(PhotosUI)
    @MainActor
    private func importAvatar(_ item: PhotosPickerItem) async {
      defer { avatarSelection = nil }
      do {
        guard let data = try await item.loadTransferable(type: Data.self) else {
          throw ProfileRemoteError.malformedResponse
        }
        let mediaType = avatarMediaType(item.supportedContentTypes)
        let upload = try AvatarUpload(
          data: data,
          fileName: "avatar.\(mediaType.preferredFileExtension)",
          mediaType: mediaType
        )
        store.uploadAvatar(upload)
      } catch {
        // Route local picker errors through the same user-visible channel.
        store.presentLocalError(ProfileStore.userFacingMessage(for: error))
      }
    }

    private func avatarMediaType(_ contentTypes: [UTType]) -> AvatarMediaType {
      if contentTypes.contains(where: { $0.conforms(to: .png) }) { return .png }
      if contentTypes.contains(where: { $0.conforms(to: .gif) }) { return .gif }
      if contentTypes.contains(where: {
        $0.identifier == "org.webmproject.webp"
          || $0.identifier == "public.webp"
      }) {
        return .webp
      }
      return .jpeg
    }
  #endif
}

extension NexusProfileView where Footer == EmptyView {
  public init(store: ProfileStore) {
    self.init(store: store, openRecentCalls: nil) { EmptyView() }
  }
}

private struct ProfileHeroBackdrop: View {
  let profile: UserProfile

  var body: some View {
    Group {
      if let url = profile.avatarURL {
        NexusRemoteImage(url: url) { phase in
          if case .success(let image) = phase {
            image
              .resizable()
              .scaledToFill()
              .scaleEffect(1.08)
              .blur(radius: 7)
          } else {
            fallback
          }
        }
      } else {
        fallback
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .clipped()
    .accessibilityHidden(true)
  }

  private var fallback: some View {
    ZStack {
      LinearGradient(
        colors: [
          NexusColor.electricBlue.opacity(0.96),
          NexusColor.violet.opacity(0.88),
          NexusColor.ink,
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
      )
      Text(initials)
        .font(.system(size: 72, weight: .semibold, design: .rounded))
        .foregroundStyle(.white.opacity(0.22))
    }
  }

  private var initials: String {
    let values = profile.displayName
      .split(separator: " ")
      .prefix(2)
      .compactMap(\.first)
    return values.isEmpty ? "N" : String(values).uppercased()
  }
}

private struct ProfileQuickAction: View {
  let title: String
  let systemImage: String

  var body: some View {
    NexusLiquidPanel(cornerRadius: 12) {
      VStack(spacing: 5) {
        Image(systemName: systemImage)
          .font(.system(size: 18, weight: .semibold))
          .foregroundStyle(NexusColor.electricBlue)
          .frame(height: 22)
        Text(title)
          .font(.caption.weight(.medium))
          .foregroundStyle(.primary)
          .lineLimit(1)
          .minimumScaleFactor(0.7)
      }
      .frame(maxWidth: .infinity)
      .frame(minHeight: 58)
    }
    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
  }
}

public struct ProfileSettingsRow: View {
  @Environment(\.locale) private var locale
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  private let title: String
  private let subtitle: String
  private let value: String?
  private let systemImage: String
  private let tint: Color
  private let showsChevron: Bool

  public init(
    title: String,
    subtitle: String,
    value: String? = nil,
    systemImage: String,
    tint: Color,
    showsChevron: Bool = true
  ) {
    self.title = title
    self.subtitle = subtitle
    self.value = value
    self.systemImage = systemImage
    self.tint = tint
    self.showsChevron = showsChevron
  }

  public var body: some View {
    HStack(spacing: NexusSpacing.sm) {
      Image(systemName: systemImage)
        .font(.system(size: 16, weight: .semibold))
        .foregroundStyle(.white)
        .frame(width: 30, height: 30)
        .background(
          tint,
          in: RoundedRectangle(
            cornerRadius: 7,
            style: .continuous
          )
        )
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: NexusSpacing.xxs) {
        Text(title)
          .font(.body)
          .foregroundStyle(.primary)
          .fixedSize(horizontal: false, vertical: true)
        // The reference settings list is deliberately one-line at regular
        // Dynamic Type sizes. Keep the explanatory copy available when the
        // user needs the larger accessibility layout instead of making every
        // row look like a card.
        if dynamicTypeSize.isAccessibilitySize, !subtitle.isEmpty {
          Text(subtitle)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        if dynamicTypeSize.isAccessibilitySize, let value {
          Text(value)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      Spacer(minLength: NexusSpacing.xs)
      if !dynamicTypeSize.isAccessibilitySize, let value {
        Text(value)
          .font(.subheadline)
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .multilineTextAlignment(.trailing)
      }
      if showsChevron {
        Image(systemName: "chevron.right")
          .font(.footnote.weight(.bold))
          .foregroundStyle(.tertiary)
          .accessibilityHidden(true)
      }
    }
    .padding(.vertical, 5)
    .frame(minHeight: 52)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
    .accessibilityValue(value ?? "")
    .accessibilityHint(
      [subtitle, showsChevron ? ProfileSettingsCopy.text("Открывает раздел", "Opens settings", locale: locale) : ""]
        .filter { !$0.isEmpty }
        .joined(separator: ". ")
    )
  }
}

extension View {
  @ViewBuilder
  func profileGroupedListStyle() -> some View {
    #if os(iOS)
      listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background { ProfileGroupedBackground() }
    #else
      listStyle(.inset)
        .scrollContentBackground(.hidden)
        .background { ProfileGroupedBackground() }
    #endif
  }

  @ViewBuilder
  func profileCompactNavigationTitle() -> some View {
    #if os(iOS)
      navigationBarTitleDisplayMode(.inline)
    #else
      self
    #endif
  }
}

private struct ProfileHeroAvatar: View {
  let profile: UserProfile
  let size: CGFloat
  var showsCamera = false
  var isBusy = false

  var body: some View {
    ProfileAvatar(
      url: profile.avatarURL,
      displayName: profile.displayName,
      size: size
    )
    .overlay(alignment: .bottomLeading) {
      Circle()
        .fill(profile.isOnline ? NexusColor.success : .secondary)
        .frame(width: 20, height: 20)
        .overlay(Circle().stroke(.black.opacity(0.65), lineWidth: 3))
        .accessibilityHidden(true)
    }
    .overlay(alignment: .bottomTrailing) {
      if showsCamera {
        ZStack {
          Circle().fill(.ultraThinMaterial)
          if isBusy {
            ProgressView().controlSize(.mini).tint(.white)
          } else {
            Image(systemName: "camera.fill")
              .font(.caption.weight(.bold))
              .foregroundStyle(.white)
          }
        }
        .frame(width: 34, height: 34)
        .overlay(Circle().stroke(.white.opacity(0.55), lineWidth: 1))
      }
    }
  }
}

struct ProfileAvatar: View {
  @Environment(\.colorScheme) private var colorScheme
  let url: URL?
  let displayName: String
  let size: CGFloat

  var body: some View {
    Group {
      if let url {
        NexusRemoteImage(
          url: url,
          targetSize: CGSize(width: size, height: size)
        ) { phase in
          switch phase {
          case .success(let image):
            image.resizable().scaledToFill()
          case .empty:
            ProgressView().tint(NexusColor.loadingIndicator)
          case .failure:
            fallback
          @unknown default:
            fallback
          }
        }
      } else {
        fallback
      }
    }
    .frame(width: size, height: size)
    .background(
      colorScheme == .dark
        ? NexusColor.inkElevated
        : Color(red: 0.94, green: 0.96, blue: 0.99),
      in: Circle()
    )
    .clipShape(Circle())
    .overlay(Circle().stroke(Color.primary.opacity(0.12), lineWidth: 0.5))
    .shadow(color: Color.black.opacity(0.16), radius: 10, y: 5)
    .accessibilityLabel("Фото профиля \(displayName)")
  }

  private var fallback: some View {
    Text(
      String(
        displayName.trimmingCharacters(in: .whitespacesAndNewlines)
          .prefix(1)
      ).uppercased()
    )
    .font(.system(size: size * 0.34, weight: .bold, design: .rounded))
    .foregroundStyle(.white)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(
      LinearGradient(
        colors: [NexusColor.electricBlue, NexusColor.violet],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
      )
    )
  }
}

private struct ProfilePhotoMenu: View {
  let photo: ProfilePhoto
  let isBusy: Bool
  let makeCurrent: () -> Void
  let delete: () -> Void
  @State private var confirmsDelete = false

  var body: some View {
    Menu {
      if !photo.isCurrent {
        Button(action: makeCurrent) {
          Label("Сделать основной", systemImage: "checkmark.circle")
        }
      }
      Button(role: .destructive) {
        confirmsDelete = true
      } label: {
        Label("Удалить", systemImage: "trash")
      }
    } label: {
      ProfileAvatar(url: photo.avatarURL, displayName: "Фото", size: 72)
        .overlay(alignment: .bottomTrailing) {
          if photo.isCurrent {
            Image(systemName: "checkmark.circle.fill")
              .font(.title3)
              .symbolRenderingMode(.palette)
              .foregroundStyle(.white, NexusColor.success)
              .background(.background, in: Circle())
          }
        }
    }
    .disabled(isBusy)
    .accessibilityLabel(photo.isCurrent ? "Основное фото" : "Фото профиля")
    .accessibilityHint("Открывает действия с фото")
    .alert("Удалить фото?", isPresented: $confirmsDelete) {
      Button("Отмена", role: .cancel) {}
      Button("Удалить", role: .destructive, action: delete)
    } message: {
      Text(
        photo.isCurrent
          ? "Сервер выберет новое основное фото, если оно доступно."
          : "Фото будет удалено из истории профиля.")
    }
  }
}

struct ProfileStatusPanel<Action: View>: View {
  @Environment(\.locale) private var locale
  let title: String
  let message: String
  let systemImage: String
  let showsProgress: Bool
  let action: Action

  init(
    title: String,
    message: String,
    systemImage: String,
    showsProgress: Bool = false,
    @ViewBuilder action: () -> Action
  ) {
    self.title = title
    self.message = message
    self.systemImage = systemImage
    self.showsProgress = showsProgress
    self.action = action()
  }

  var body: some View {
    ProfileSectionSurface(cornerRadius: NexusRadius.control) {
      VStack(spacing: NexusSpacing.md) {
        if showsProgress {
          ProgressView().tint(NexusColor.loadingIndicator)
            .controlSize(.large)
            .tint(NexusColor.loadingIndicator)
        } else {
          Image(systemName: systemImage)
            .font(.system(size: 36, weight: .medium))
            .foregroundStyle(NexusColor.electricBlue)
        }
        Text(title).font(.title3.bold())
        Text(ProfileSettingsCopy.notice(message, locale: locale))
          .font(.subheadline)
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.center)
          .fixedSize(horizontal: false, vertical: true)
        action
      }
      .frame(maxWidth: .infinity)
      .padding(NexusSpacing.lg)
    }
    .accessibilityElement(children: .contain)
  }
}

extension ProfileStatusPanel where Action == EmptyView {
  init(
    title: String,
    message: String,
    systemImage: String,
    showsProgress: Bool = false
  ) {
    self.init(
      title: title,
      message: message,
      systemImage: systemImage,
      showsProgress: showsProgress
    ) { EmptyView() }
  }
}

extension ProfileStatusPanel where Action == ProfileRetryButton {
  init(
    title: String,
    message: String,
    systemImage: String,
    retry: @escaping () -> Void
  ) {
    self.init(
      title: title,
      message: message,
      systemImage: systemImage
    ) {
      ProfileRetryButton(retry: retry)
    }
  }
}

struct ProfileRetryButton: View {
  @Environment(\.locale) private var locale
  let retry: () -> Void

  var body: some View {
    NexusGlassButton(action: retry) {
      Text(ProfileSettingsCopy.text("Повторить", "Retry", locale: locale))
    }
  }
}

struct ProfileInlineNotice: View {
  @Environment(\.locale) private var locale
  let message: String
  let systemImage: String
  private let tone: NexusStatusNoticeTone
  private let noticeIdentifier: String

  init(message: String, tint _: Color, systemImage: String) {
    self.message = message
    self.systemImage = systemImage

    switch systemImage {
    case "exclamationmark.triangle.fill":
      tone = .critical
      noticeIdentifier = "profile-inline-error"
    case "arrow.clockwise.circle",
      "photo.on.rectangle.angled",
      "externaldrive.badge.shield.half.filled",
      "cart.badge.questionmark":
      tone = .warning
      noticeIdentifier = "profile-inline-warning"
    case "checkmark.shield.fill", "globe.badge.chevron.backward":
      tone = .success
      noticeIdentifier = "profile-inline-success"
    default:
      tone = .information
      noticeIdentifier = "profile-inline-information"
    }
  }

  var body: some View {
    NexusStatusNotice(
      message: ProfileSettingsCopy.notice(message, locale: locale),
      systemImage: systemImage,
      tone: tone,
      accessibilityIdentifier: noticeIdentifier
    )
  }
}

struct ProfileMessageBanner: View {
  @Environment(\.locale) private var locale
  let message: String
  let tint: Color
  let systemImage: String
  let dismiss: () -> Void

  var body: some View {
    let isSuccess = systemImage == "checkmark.circle.fill"
    NexusStatusNotice(
      message: ProfileSettingsCopy.notice(message, locale: locale),
      systemImage: systemImage,
      tone: isSuccess ? .success : .critical,
      accessibilityIdentifier: isSuccess
        ? "profile-feedback-success"
        : "profile-feedback-error",
      dismissAccessibilityLabel: ProfileSettingsCopy.text("Закрыть сообщение", "Dismiss message", locale: locale),
      dismiss: dismiss
    )
  }
}

private struct ProfileSectionSurface<Content: View>: View {
  private let cornerRadius: CGFloat
  private let content: Content

  init(
    cornerRadius: CGFloat,
    @ViewBuilder content: () -> Content
  ) {
    self.cornerRadius = cornerRadius
    self.content = content()
  }

  var body: some View {
    ProfileGroupedSurface(cornerRadius: cornerRadius) { content }
  }
}
