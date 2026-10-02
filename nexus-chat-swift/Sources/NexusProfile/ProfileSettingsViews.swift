import CoreImage
import CoreImage.CIFilterBuiltins
import NexusDesignSystem
import NexusDomain
import Observation
import SwiftUI

#if canImport(PhotosUI)
  import PhotosUI
  import UniformTypeIdentifiers
#endif

enum ProfileEditorMetrics {
  static let horizontalInset: CGFloat = 16
  static let navigationButtonMinWidth: CGFloat = 88
  static let avatarSize: CGFloat = 116
  static let groupRadius: CGFloat = 26
  static let rowMinHeight: CGFloat = 58
}

public struct ProfileEditorView: View {
  @Environment(\.locale) private var locale

  private func copy(_ russian: String, _ english: String) -> String {
    ProfileSettingsCopy.text(russian, english, locale: locale)
  }
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @Bindable private var store: ProfileStore
  private let dismiss: () -> Void
  @State private var saveRequestID: UUID?

  #if canImport(PhotosUI)
    @State private var avatarSelection: PhotosPickerItem?
    @State private var avatarImport = ProfileAvatarImportController()
  #endif

  public init(store: ProfileStore, dismiss: @escaping () -> Void = {}) {
    self.store = store
    self.dismiss = dismiss
  }

  public var body: some View {
    ZStack {
      NexusFormBackground()
      VStack(spacing: 0) {
        editorNavigationBar
        ScrollView {
          VStack(spacing: 24) {
            editorMessage
            avatarEditor
            nameAndBioGroup
            accountGroup
            statusGroup
          }
          .frame(maxWidth: 620)
          .frame(maxWidth: .infinity)
          .padding(.horizontal, ProfileEditorMetrics.horizontalInset)
          .padding(.top, 18)
          .padding(.bottom, 36)
        }
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("profile-editor-scroll")
      }
    }
    .modifier(ProfileEditorNavigationBarVisibility())
    .interactiveDismissDisabled(
      hasDraftChanges || store.isProfileMutationRunning || isAvatarImportRunning
    )
    .task(id: saveRequestID) {
      guard let requestID = saveRequestID else { return }
      await store.waitForMutation()
      guard !Task.isCancelled, saveRequestID == requestID else { return }
      saveRequestID = nil
      if store.errorMessage == nil { dismiss() }
    }
    .onDisappear {
      saveRequestID = nil
      #if canImport(PhotosUI)
        cancelAvatarImport()
      #endif
    }
  }

  private var editorNavigationBar: some View {
    Group {
      if dynamicTypeSize.isAccessibilitySize {
        VStack(spacing: 10) {
          editorTitle
            .fixedSize(horizontal: false, vertical: true)
          ViewThatFits(in: .horizontal) {
            editorNavigationActions(minimumSpacing: 12)
            VStack(spacing: 8) {
              editorCancelButton
              editorDoneButton
            }
            .frame(maxWidth: .infinity)
          }
        }
      } else {
        ZStack {
          editorNavigationActions(minimumSpacing: 84)
          editorTitle
            .lineLimit(1)
            .minimumScaleFactor(0.72)
            .padding(.horizontal, 106)
        }
      }
    }
    .frame(minHeight: dynamicTypeSize.isAccessibilitySize ? 68 : 56)
    .padding(.horizontal, ProfileEditorMetrics.horizontalInset)
    .padding(.vertical, 6)
  }

  private var editorTitle: some View {
    Text(copy("Изменить профиль", "Edit profile"))
      .font(.headline)
      .multilineTextAlignment(.center)
      .allowsHitTesting(false)
      .accessibilityAddTraits(.isHeader)
  }

  private func editorNavigationActions(minimumSpacing: CGFloat) -> some View {
    HStack(spacing: 12) {
      editorCancelButton
      Spacer(minLength: minimumSpacing)
      editorDoneButton
    }
  }

  private var editorCancelButton: some View {
    editorNavigationButton(copy("Отмена", "Cancel"), action: cancel)
      .accessibilityIdentifier("profile-editor-cancel")
  }

  private var editorDoneButton: some View {
    editorNavigationButton(copy("Готово", "Done"), action: saveAndDismiss)
      .disabled(!canSaveProfile)
      .opacity(canSaveProfile ? 1 : 0.48)
      .accessibilityIdentifier("profile-editor-done")
  }

  private var canSaveProfile: Bool {
    draftsAreValid && !store.isProfileMutationRunning && !isAvatarImportRunning
  }

  private var isAvatarImportRunning: Bool {
    #if canImport(PhotosUI)
      avatarImport.isImporting
    #else
      false
    #endif
  }

  private func editorNavigationButton(
    _ title: String,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      NexusLiquidCapsule {
        Text(title)
          .font(.body.weight(.medium))
          .lineLimit(1)
          .fixedSize(horizontal: true, vertical: false)
          .padding(.horizontal, 16)
          .frame(
            minWidth: ProfileEditorMetrics.navigationButtonMinWidth,
            minHeight: NexusControlMetric.iconButton
          )
      }
      .contentShape(Capsule())
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(title)
    }
    .buttonStyle(NexusLiquidPressStyle())
  }

  @ViewBuilder
  private var avatarEditor: some View {
    if let profile = store.profile {
      #if canImport(PhotosUI)
        let isImporting = isAvatarImportRunning
        PhotosPicker(selection: $avatarSelection, matching: .images) {
          VStack(spacing: 10) {
            ProfileAvatar(
              url: profile.avatarURL,
              displayName: profile.displayName,
              size: ProfileEditorMetrics.avatarSize
            )
            .overlay(Circle().stroke(Color.primary.opacity(0.18), lineWidth: 1))
            .overlay(alignment: .bottomTrailing) {
              Image(systemName: "camera.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(NexusColor.electricBlue, in: Circle())
                .overlay(
                  Circle().stroke(Color.primary.opacity(0.18), lineWidth: 3)
                )
            }
            HStack(spacing: 8) {
              if isImporting {
                ProgressView().tint(NexusColor.loadingIndicator)
              }
              Text(isImporting ? copy("Готовим фотографию…", "Preparing photo…") : copy("Изменить фотографию", "Change photo"))
            }
            .font(.body.weight(.medium))
            .foregroundStyle(NexusColor.electricBlue)
          }
        }
        .buttonStyle(NexusLiquidPressStyle())
        .disabled(store.isProfileMutationRunning)
        .onChange(of: avatarSelection) { _, item in
          guard let item else { return }
          importAvatar(item)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(copy("Изменить фотографию профиля", "Change profile photo"))
        .accessibilityValue(isImporting ? copy("Подготовка фотографии", "Preparing photo") : "")
      #else
        ProfileAvatar(
          url: profile.avatarURL,
          displayName: profile.displayName,
          size: ProfileEditorMetrics.avatarSize
        )
      #endif
    }
  }

  private var nameAndBioGroup: some View {
    VStack(alignment: .leading, spacing: 8) {
      NexusLiquidPanel(cornerRadius: ProfileEditorMetrics.groupRadius) {
        VStack(spacing: 0) {
          ProfileEditorTextRow(
            title: copy("Имя", "Name"),
            systemImage: "person.fill",
            text: $store.displayNameDraft,
            kind: .displayName,
            accessibilityIdentifier: "profile-editor-name"
          )
          .disabled(!store.capabilities.displayNameEditing.isAvailable)
          ProfileEditorDivider()
          ProfileEditorTextRow(
            title: copy("О себе", "About"),
            systemImage: "text.alignleft",
            text: $store.bioDraft,
            kind: .standard,
            axis: .vertical,
            accessibilityIdentifier: "profile-editor-bio"
          )
        }
      }
      if let reason = store.capabilities.displayNameEditing.unavailableReason {
        Text(ProfileSettingsCopy.notice(reason, locale: locale))
          .font(.caption)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.horizontal, 18)
      }
    }
  }

  private var accountGroup: some View {
    NexusLiquidPanel(cornerRadius: ProfileEditorMetrics.groupRadius) {
      VStack(spacing: 0) {
        ProfileEditorTextRow(
          title: copy("Имя пользователя", "Username"),
          systemImage: "at",
          text: $store.usernameDraft,
          kind: .username,
          accessibilityIdentifier: "profile-editor-username"
        )
        if let email = store.profile?.email, !email.isEmpty {
          ProfileEditorDivider()
          ProfileEditorReadOnlyRow(
            title: copy("Почта для входа", "Sign-in email"),
            value: email,
            systemImage: "envelope.fill"
          )
          .accessibilityIdentifier("profile-editor-email")
        }
      }
    }
  }

  private var statusGroup: some View {
    VStack(spacing: 8) {
      NexusLiquidPanel(cornerRadius: ProfileEditorMetrics.groupRadius) {
        ProfileEditorTextRow(
          title: copy("Статус", "Status"),
          systemImage: "face.smiling.fill",
          text: $store.statusDraft,
          kind: .standard,
          accessibilityIdentifier: "profile-editor-status"
        )
      }
      let layout = dynamicTypeSize.isAccessibilitySize
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
        : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
      layout {
        Text(copy("Пустое поле удалит статус", "Leave blank to remove your status"))
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
        Text("\(store.statusDraft.count)/\(ProfileInputPolicy.maximumStatusLength)")
          .monospacedDigit()
          .fixedSize()
          .foregroundStyle(
            store.statusDraft.count > ProfileInputPolicy.maximumStatusLength
              ? NexusColor.danger : .secondary
          )
      }
      .font(.caption)
      .foregroundStyle(.secondary)
      .padding(.horizontal, 16)
    }
  }

  private func cancel() {
    saveRequestID = nil
    #if canImport(PhotosUI)
      cancelAvatarImport()
    #endif
    store.discardProfileDraftChanges()
    dismiss()
  }

  private func saveAndDismiss() {
    guard canSaveProfile else { return }
    guard hasDraftChanges else {
      dismiss()
      return
    }
    store.saveProfileDrafts()
    saveRequestID = UUID()
  }

  @ViewBuilder
  private var editorMessage: some View {
    if let error = store.errorMessage {
      ProfileMessageBanner(
        message: error,
        tint: NexusColor.danger,
        systemImage: "exclamationmark.triangle.fill",
        dismiss: store.clearMessages
      )
    } else if let notice = store.noticeMessage {
      ProfileMessageBanner(
        message: notice,
        tint: NexusColor.success,
        systemImage: "checkmark.circle.fill",
        dismiss: store.clearMessages
      )
    }
  }

  private var hasDraftChanges: Bool {
    guard let profile = store.profile else { return false }
    return store.usernameDraft != profile.username
      || store.displayNameDraft != profile.displayName
      || store.bioDraft != (profile.bio ?? "")
      || store.statusDraft != (profile.status ?? "")
  }

  private var draftsAreValid: Bool {
    guard store.profile != nil,
      (try? ProfileInputPolicy.username(store.usernameDraft)) != nil,
      (try? ProfileInputPolicy.displayName(store.displayNameDraft)) != nil,
      (try? ProfileInputPolicy.bio(store.bioDraft)) != nil,
      (try? ProfileInputPolicy.status(store.statusDraft)) != nil,
      store.bioDraft.count <= maximumBioLength
    else { return false }
    let changesDisplayName = store.displayNameDraft != store.profile?.displayName
    return !changesDisplayName
      || store.capabilities.displayNameEditing.isAvailable
  }

  private var maximumBioLength: Int {
    let serverLimit = store.entitlements?.maximumBioLength ?? 0
    guard serverLimit > 0 else {
      return ProfileInputPolicy.maximumBioLength
    }
    return min(
      ProfileInputPolicy.maximumBioLength,
      serverLimit
    )
  }

  #if canImport(PhotosUI)
    @MainActor
    private func importAvatar(_ item: PhotosPickerItem) {
      avatarImport.start {
        guard let data = try await item.loadTransferable(type: Data.self) else {
          throw ProfileRemoteError.malformedResponse
        }
        let mediaType = avatarMediaType(item.supportedContentTypes)
        return try AvatarUpload(
          data: data,
          fileName: "avatar.\(mediaType.preferredFileExtension)",
          mediaType: mediaType
        )
      } commit: { upload in
        store.uploadAvatar(upload)
      } onFailure: { error in
        store.presentLocalError(ProfileStore.userFacingMessage(for: error))
      } onFinish: {
        avatarSelection = nil
      }
    }

    private func cancelAvatarImport() {
      avatarImport.cancel()
      avatarSelection = nil
    }

    private func avatarMediaType(_ contentTypes: [UTType]) -> AvatarMediaType {
      if contentTypes.contains(where: { $0.conforms(to: .png) }) { return .png }
      if contentTypes.contains(where: { $0.conforms(to: .gif) }) { return .gif }
      if contentTypes.contains(where: {
        $0.identifier == "org.webmproject.webp"
          || $0.identifier == "public.webp"
      }) { return .webp }
      return .jpeg
    }
  #endif
}

private struct ProfileEditorNavigationBarVisibility: ViewModifier {
  @ViewBuilder
  func body(content: Content) -> some View {
    #if os(iOS)
      content
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
    #else
      content
    #endif
  }
}

private struct ProfileEditorTextRow: View {
  let title: String
  let systemImage: String
  @Binding var text: String
  let kind: NexusInputKind
  var axis: Axis = .horizontal
  let accessibilityIdentifier: String

  var body: some View {
    HStack(alignment: .top, spacing: 13) {
      Image(systemName: systemImage)
        .font(.system(size: 17, weight: .medium))
        .foregroundStyle(NexusColor.electricBlue)
        .frame(width: 24)
        .padding(.top, 3)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 5) {
        Text(title)
          .font(.caption.weight(.medium))
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityHidden(true)
        configuredField
          .font(.body)
          .lineLimit(axis == .vertical ? 4 : 1)
          .frame(
            maxWidth: .infinity,
            minHeight: NexusControlMetric.minimumTouch,
            alignment: .leading
          )
          .contentShape(Rectangle())
          .accessibilityLabel(title)
          .accessibilityIdentifier(accessibilityIdentifier)
      }
    }
    .padding(.horizontal, 18)
    .padding(.vertical, 12)
    .frame(minHeight: ProfileEditorMetrics.rowMinHeight)
  }

  @ViewBuilder
  private var configuredField: some View {
    #if os(iOS)
      switch kind {
      case .username:
        field
          .keyboardType(.asciiCapable)
          .textContentType(.username)
          .textInputAutocapitalization(.never)
      case .displayName:
        field
          .textContentType(.name)
          .textInputAutocapitalization(.words)
      case .email:
        field
          .keyboardType(.emailAddress)
          .textContentType(.emailAddress)
          .textInputAutocapitalization(.never)
      case .oneTimeCode:
        field.keyboardType(.numberPad)
      case .standard:
        field
      }
    #else
      field
    #endif
  }

  private var field: some View {
    TextField(title, text: $text, axis: axis)
      .autocorrectionDisabled()
  }
}

private struct ProfileEditorReadOnlyRow: View {
  let title: String
  let value: String
  let systemImage: String

  var body: some View {
    HStack(alignment: .top, spacing: 13) {
      Image(systemName: systemImage)
        .font(.system(size: 17, weight: .medium))
        .foregroundStyle(NexusColor.electricBlue)
        .frame(width: 24)
        .padding(.top, 3)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 5) {
        Text(title)
          .font(.caption.weight(.medium))
          .foregroundStyle(.secondary)
        Text(value)
          .font(.body)
          .fixedSize(horizontal: false, vertical: true)
          .textSelection(.enabled)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .font(.body)
    .padding(.horizontal, 18)
    .padding(.vertical, 14)
    .frame(minHeight: ProfileEditorMetrics.rowMinHeight)
    .accessibilityElement(children: .combine)
  }
}

private struct ProfileEditorDivider: View {
  var body: some View {
    Divider()
      .overlay(NexusColor.separator)
      .padding(.leading, 55)
      .accessibilityHidden(true)
  }
}

public struct ActiveSessionsView: View {
  @Environment(\.locale) private var locale

  private func copy(_ russian: String, _ english: String) -> String {
    ProfileSettingsCopy.text(russian, english, locale: locale)
  }
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @Bindable private var store: ProfileStore
  @State private var confirmsRevokeOthers = false

  public init(store: ProfileStore) {
    self.store = store
  }

  public var body: some View {
    List {
      localMessage
      sessionContent
    }
    .profileGroupedListStyle()
    .navigationTitle(copy("Устройства", "Devices"))
    .profileCompactNavigationTitle()
    .task {
      if store.sessionsPhase == .idle { store.loadSessions() }
    }
    .alert(copy("Завершить другие сессии?", "End other sessions?"), isPresented: $confirmsRevokeOthers) {
      Button(copy("Отмена", "Cancel"), role: .cancel) {}
      Button(copy("Завершить", "End session"), role: .destructive) {
        store.revokeOtherSessions()
      }
    } message: {
      Text(copy("Доступ останется только у текущего устройства.", "Only this device will remain signed in."))
    }
  }

  @ViewBuilder
  private var sessionContent: some View {
    switch store.sessionsPhase {
    case .idle, .loading:
      ProfileStatusPanel(
        title: copy("Проверяем сессии", "Checking sessions"),
        message: copy("Получаем список активных устройств", "Loading your signed-in devices"),
        systemImage: "laptopcomputer.and.iphone",
        showsProgress: true
      )
    case .failed(let message):
      ProfileStatusPanel(
        title: copy("Сессии недоступны", "Sessions unavailable"),
        message: message,
        systemImage: "wifi.exclamationmark",
        retry: store.refreshSessions
      )
    case .loaded:
      if store.sessions.isEmpty {
        ProfileStatusPanel(
          title: copy("Активных сессий нет", "No active sessions"),
          message: copy("Здесь появятся устройства, на которых выполнен вход в Nexus", "Devices signed in to Nexus will appear here"),
          systemImage: "laptopcomputer.slash"
        )
      } else {
        let current = sortedSessions.filter(\.isCurrent)
        let others = sortedSessions.filter { !$0.isCurrent }
        if !current.isEmpty {
          sessionGroup(title: copy("Это устройство", "This device"), sessions: current)
        }
        if !others.isEmpty {
          sessionGroup(title: copy("Другие сессии", "Other sessions"), sessions: others)
          Section {
            Button(role: .destructive) {
              confirmsRevokeOthers = true
            } label: {
              HStack {
                Spacer()
                if store.isRevokingOtherSessions {
                  ProgressView().tint(NexusColor.loadingIndicator).controlSize(.small)
                } else {
                  Text(copy("Завершить другие сессии", "End other sessions"))
                }
                Spacer()
              }
              .frame(minHeight: NexusControlMetric.minimumTouch)
            }
            .disabled(store.isRevokingOtherSessions)
          }
        }
      }
    }
  }

  private func sessionGroup(
    title: String,
    sessions: [ActiveSession]
  ) -> some View {
    Section(title) {
      ForEach(sessions) { session in
        sessionRow(session)
      }
    }
  }

  private func sessionRow(_ session: ActiveSession) -> some View {
    HStack(
      alignment: dynamicTypeSize.isAccessibilitySize ? .top : .center,
      spacing: NexusSpacing.sm
    ) {
      let tint = session.isCurrent ? NexusColor.success : NexusColor.cyan
      Image(systemName: sessionIcon(session.deviceType))
        .font(.headline.weight(.semibold))
        .foregroundStyle(tint)
        .frame(width: 44, height: 44)
        .background(
          tint.opacity(0.14),
          in: RoundedRectangle(
            cornerRadius: 12,
            style: .continuous
          )
        )
        .accessibilityHidden(true)

      VStack(alignment: .leading, spacing: 3) {
        Text(
          session.deviceName.isEmpty
            ? copy("Неизвестное устройство", "Unknown device") : session.deviceName
        )
        .font(.body.weight(.semibold))
        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
        .fixedSize(horizontal: false, vertical: true)
        Text(sessionSubtitle(session))
          .font(.caption)
          .foregroundStyle(.secondary)
          .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
          .fixedSize(horizontal: false, vertical: true)
        if !session.ipAddress.isEmpty {
          Text(session.ipAddress)
            .font(.caption2.monospaced())
            .foregroundStyle(.tertiary)
            .fixedSize(horizontal: false, vertical: true)
        }
        if session.isCurrent && dynamicTypeSize.isAccessibilitySize {
          currentSessionBadge
        }
      }
      .accessibilityElement(children: .combine)

      Spacer(minLength: NexusSpacing.xs)

      if session.isCurrent && !dynamicTypeSize.isAccessibilitySize {
        currentSessionBadge
      } else if !session.isCurrent {
        Button(role: .destructive) {
          store.revokeSession(session)
        } label: {
          Group {
            if store.revokingSessionIDs.contains(session.id) {
              ProgressView().tint(NexusColor.loadingIndicator).controlSize(.small)
            } else {
              Image(systemName: "xmark.shield.fill")
            }
          }
          .frame(
            minWidth: NexusControlMetric.minimumTouch,
            minHeight: NexusControlMetric.minimumTouch
          )
          .contentShape(Rectangle())
        }
        .buttonStyle(.bordered)
        .disabled(store.revokingSessionIDs.contains(session.id))
        .accessibilityLabel(copy("Завершить сессию", "End session"))
        .accessibilityHint(session.deviceName)
      }
    }
    .padding(.horizontal, NexusSpacing.xs)
    .padding(.vertical, 8)
    .frame(minHeight: 68)
  }

  private var currentSessionBadge: some View {
    Text(copy("Текущая", "Current"))
      .font(.caption.weight(.semibold))
      .foregroundStyle(NexusColor.success)
      .padding(.horizontal, 8)
      .padding(.vertical, 4)
      .fixedSize(horizontal: false, vertical: true)
      .background(NexusColor.success.opacity(0.12), in: Capsule())
  }

  private func sessionSubtitle(_ session: ActiveSession) -> String {
    let activity = session.lastActiveAt.map { $0.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale)) } ?? copy("активность не указана", "last activity unavailable")
    return "\(session.deviceType) • \(activity) • \(notificationTitle(session.notificationStatus))"
  }

  @ViewBuilder
  private var localMessage: some View {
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

  private var sortedSessions: [ActiveSession] {
    store.sessions.sorted {
      if $0.isCurrent != $1.isCurrent { return $0.isCurrent }
      return ($0.lastActiveAt ?? .distantPast) > ($1.lastActiveAt ?? .distantPast)
    }
  }

  private func sessionIcon(_ type: String) -> String {
    switch type.lowercased() {
    case "web": "globe"
    case "desktop", "macos", "windows", "linux": "desktopcomputer"
    case "tablet", "ipad": "ipad"
    default: "iphone"
    }
  }

  private func notificationTitle(_ status: SessionNotificationStatus) -> String {
    switch status {
    case .enabled: copy("Включены", "Enabled")
    case .browserNotEnabled: copy("Не включены в браузере", "Not enabled in browser")
    case .permissionDenied: copy("Запрещены системой", "Blocked by system")
    case .tokenUnavailable: copy("Токен недоступен", "Push registration unavailable")
    case .notEnabled: copy("Не включены", "Not enabled")
    }
  }

}

public struct PrivacySettingsView: View {
  @Environment(\.locale) private var locale

  private func copy(_ russian: String, _ english: String) -> String {
    ProfileSettingsCopy.text(russian, english, locale: locale)
  }
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @Bindable private var store: ProfileStore
  @State private var confirmsReset = false

  public init(store: ProfileStore) {
    self.store = store
  }

  public var body: some View {
    List {
      localMessage
      securityContent
      privacyContent
    }
    .profileGroupedListStyle()
    .navigationTitle(copy("Конфиденциальность", "Privacy"))
    .profileCompactNavigationTitle()
    .task {
      if store.privacyPhase == .idle { store.loadPrivacy() }
      if store.blockedUsersPhase == .idle { store.loadBlockedUsers() }
      if store.appLockPhase == .idle { store.loadAppLockState() }
    }
    .alert(copy("Сбросить настройки?", "Reset settings?"), isPresented: $confirmsReset) {
      Button(copy("Отмена", "Cancel"), role: .cancel) {}
      Button(copy("Сбросить", "Reset"), role: .destructive) {
        store.updatePrivacy(.reset)
      }
    } message: {
      Text(copy("Все категории вернутся к значению «Все», дополнительные ограничения выключатся.", "All categories will reset to Everyone and additional restrictions will be disabled."))
    }
  }

  @ViewBuilder
  private var privacyContent: some View {
    switch store.privacyPhase {
    case .idle, .loading:
      ProfileStatusPanel(
        title: copy("Загружаем приватность", "Loading privacy settings"),
        message: copy("Обновляем настройки доступа к вашим данным", "Updating who can access your information"),
        systemImage: "hand.raised.fill",
        showsProgress: true
      )
    case .failed(let message):
      ProfileStatusPanel(
        title: copy("Настройки недоступны", "Settings unavailable"),
        message: message,
        systemImage: "lock.trianglebadge.exclamationmark",
        retry: store.loadPrivacy
      )
    case .loaded:
      if let privacy = store.privacy {
        Group {
          privacyCategoryGroup(
            title: copy("КТО ВИДИТ МОИ ДАННЫЕ", "WHO CAN SEE MY INFORMATION"),
            categories: [.lastSeen, .profilePhoto, .bio, .status],
            settings: privacy
          )

          privacyCategoryGroup(
            title: copy("ОБЩЕНИЕ", "COMMUNICATION"),
            categories: [.calls, .groups, .readReceipts],
            settings: privacy
          )

          Section(copy("Дополнительно", "Additional settings")) {
            privacyToggle(
              title: copy("Скрывать мой онлайн", "Hide online status"),
              subtitle: copy("Не показывать текущую активность", "Hide when you are active"),
              systemImage: "eye.slash.fill",
              isOn: privacy.hideMyOnline,
              change: PrivacyChange.hideMyOnline
            )
            privacyToggle(
              title: copy("Блокировать неизвестных", "Block unknown contacts"),
              subtitle: copy("Ограничить обращения не из контактов", "Limit messages from people outside your contacts"),
              systemImage: "person.crop.circle.badge.xmark",
              isOn: privacy.blockUnknown,
              change: PrivacyChange.blockUnknown
            )
          }

          Section {
            Button(role: .destructive) {
              confirmsReset = true
            } label: {
              HStack {
                Spacer()
                Text(copy("Сбросить настройки", "Reset settings"))
                Spacer()
              }
            }
            .disabled(store.isPrivacyMutationRunning)
          }
        }
      }
    }
  }

  private func privacyRow(
    _ category: PrivacyCategory,
    settings: PrivacySettings
  ) -> some View {
    NavigationLink {
      PrivacyVisibilityPickerView(store: store, category: category)
    } label: {
      HStack(spacing: NexusSpacing.sm) {
        Image(systemName: category.systemImage)
          .font(.system(size: 15, weight: .semibold))
          .foregroundStyle(.white)
          .frame(width: 30, height: 30)
          .background(
            privacyTint(category),
            in: RoundedRectangle(
              cornerRadius: 7,
              style: .continuous
            )
          )
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 4) {
          Text(ProfileSettingsCopy.privacyCategory(category, locale: locale))
            .font(.body)
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
          if dynamicTypeSize.isAccessibilitySize {
            Text(ProfileSettingsCopy.visibility(settings[category], locale: locale))
              .font(.subheadline)
              .foregroundStyle(.secondary)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
        Spacer(minLength: NexusSpacing.sm)
        if !dynamicTypeSize.isAccessibilitySize {
          Text(ProfileSettingsCopy.visibility(settings[category], locale: locale))
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.trailing)
        }
      }
      .frame(minHeight: 50)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .combine)
    .accessibilityHint(copy("Изменяет видимость", "Changes visibility"))
  }

  private func privacyCategoryGroup(
    title: String,
    categories: [PrivacyCategory],
    settings: PrivacySettings
  ) -> some View {
    Section(title) {
      ForEach(categories, id: \.self) { category in
        privacyRow(category, settings: settings)
      }
    }
  }

  private func privacyTint(_ category: PrivacyCategory) -> Color {
    switch category {
    case .lastSeen: NexusColor.cyan
    case .profilePhoto: NexusColor.electricBlue
    case .bio: NexusColor.violet
    case .status: NexusColor.success
    case .calls: NexusColor.success
    case .groups: NexusColor.electricBlue
    case .readReceipts: NexusColor.cyan
    }
  }

  private func privacyToggle(
    title: String,
    subtitle: String,
    systemImage: String,
    isOn: Bool,
    change: @escaping (Bool) -> PrivacyChange
  ) -> some View {
    Toggle(
      isOn: Binding(
        get: { isOn },
        set: { store.updatePrivacy(change($0)) }
      )
    ) {
      Label {
        VStack(alignment: .leading, spacing: NexusSpacing.xxs) {
          Text(title).font(.subheadline.weight(.semibold))
          Text(subtitle).font(.caption).foregroundStyle(.secondary)
        }
      } icon: {
        Image(systemName: systemImage).foregroundStyle(NexusColor.cyan)
      }
    }
    .disabled(store.isPrivacyMutationRunning)
    .tint(NexusColor.electricBlue)
  }

  @ViewBuilder
  private var blockedContent: some View {
    VStack(alignment: .leading, spacing: NexusSpacing.sm) {
      Text(copy("ЗАБЛОКИРОВАННЫЕ", "BLOCKED PEOPLE"))
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, NexusSpacing.xs)
      switch store.blockedUsersPhase {
      case .idle, .loading:
        NexusGlassSurface(cornerRadius: NexusRadius.control) {
          HStack(spacing: NexusSpacing.sm) {
            ProgressView().tint(NexusColor.loadingIndicator).controlSize(.small)
            Text(copy("Загружаем список…", "Loading list…")).font(.subheadline)
            Spacer()
          }
          .padding(NexusSpacing.md)
        }
      case .failed(let message):
        ProfileStatusPanel(
          title: copy("Список недоступен", "List unavailable"),
          message: message,
          systemImage: "person.crop.circle.badge.exclamationmark",
          retry: store.loadBlockedUsers
        )
      case .loaded:
        if store.blockedUsers.isEmpty {
          ProfileInlineNotice(
            message: copy("Заблокированных пользователей нет", "No blocked people"),
            tint: NexusColor.success,
            systemImage: "checkmark.shield.fill"
          )
        } else {
          NexusGlassSurface {
            VStack(spacing: NexusSpacing.sm) {
              ForEach(store.blockedUsers) { user in
                HStack(spacing: NexusSpacing.sm) {
                  ProfileAvatar(
                    url: user.avatarURL,
                    displayName: user.displayName,
                    size: 46
                  )
                  VStack(alignment: .leading) {
                    Text(user.displayName).font(.headline)
                    Text("@\(user.username)")
                      .font(.caption)
                      .foregroundStyle(.secondary)
                  }
                  Spacer()
                  Button(copy("Разблокировать", "Unblock")) {
                    store.unblockUser(user)
                  }
                  .buttonStyle(.bordered)
                  .disabled(
                    store.unblockingUserIDs.contains(
                      user.userID.rawValue
                    )
                  )
                }
                .frame(minHeight: 58)
              }
            }
            .padding(NexusSpacing.md)
          }
        }
      }
    }
  }

  private var securityContent: some View {
    Section(copy("Безопасность", "Security")) {
      NavigationLink {
        ProfileBlockedUsersView(store: store)
      } label: {
        ProfileSettingsRow(
          title: copy("Чёрный список", "Blocked people"),
          subtitle: copy("Кто не может связаться с вами", "People who cannot contact you"),
          value: blockedValue,
          systemImage: "person.crop.circle.badge.minus",
          tint: NexusColor.danger,
          showsChevron: false
        )
      }
      NavigationLink {
        ProfileAppLockView(store: store)
      } label: {
        ProfileSettingsRow(
          title: copy("Код-пароль и Face ID", "Passcode and Face ID"),
          subtitle: copy("Защита доступа к приложению", "Protect access to the app"),
          value: appLockValue,
          systemImage: "lock.fill",
          tint: NexusColor.success,
          showsChevron: false
        )
      }
    }
    .buttonStyle(.plain)
  }

  private var blockedValue: String {
    switch store.blockedUsersPhase {
    case .idle, .loading: "…"
    case .failed: copy("Недоступно", "Unavailable")
    case .loaded: "\(store.blockedUsers.count)"
    }
  }

  private var appLockValue: String {
    switch store.appLockPhase {
    case .idle, .loading: "…"
    case .failed: copy("Недоступно", "Unavailable")
    case .loaded: store.appLockState?.isEnabled == true ? copy("Вкл.", "On") : copy("Выкл.", "Off")
    }
  }

  @ViewBuilder
  private var localMessage: some View {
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
}

public struct ProfileAppearanceView: View {
  @Environment(\.locale) private var locale
  @Bindable private var store: ProfileStore
  @AppStorage private var chatBackgroundRawValue: String
  @State private var appIconStore: NexusAppIconStore

  public init(store: ProfileStore) {
    self.store = store
    _appIconStore = State(initialValue: NexusAppIconStore())
    _chatBackgroundRawValue = AppStorage(
      wrappedValue: NexusChatBackgroundSelection.automatic.rawValue,
      NexusChatBackgroundPreferences.selectionKey(accountID: store.accountID?.rawValue)
    )
  }

  public var body: some View {
    ProfilePreferencesCanvas(identifier: "profile-appearance-scroll") {
      Text(copy("Выберите настроение Nexus. Тема и фон сохраняются для этого аккаунта.",
                "Make Nexus your own. The theme and wallpaper are saved for this account."))
        .font(.subheadline).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      ProfilePreferenceFeedback(store: store)
      ProfilePreferenceSection(title: copy("Тема", "Theme")) {
        NexusLiquidPanel(cornerRadius: 26) {
          VStack(spacing: 0) {
            ForEach(ProfileAppearance.allCases) { appearance in
              if appearance != ProfileAppearance.allCases.first {
                Divider().padding(.leading, 72)
              }
              selectionCard(appearance)
            }
          }
        }
      }
      ProfilePreferenceSection(title: copy("Фон чатов", "Chat wallpaper")) {
        NexusLiquidPanel(cornerRadius: 26) {
          NavigationLink {
            ProfileChatBackgroundView(accountID: store.accountID?.rawValue)
          } label: {
            HStack(spacing: 14) {
              NexusLiveChatBackground(accountID: store.accountID?.rawValue)
                .frame(width: 46, height: 62)
                .clipShape(RoundedRectangle(cornerRadius: 11))
                .accessibilityHidden(true)
              VStack(alignment: .leading, spacing: 4) {
                Text(copy("Фон чатов", "Chat wallpaper")).font(.body.weight(.medium))
                Text(ProfileSettingsCopy.background(chatBackgroundSelection, locale: locale))
                  .font(.caption).foregroundStyle(.secondary)
              }
              .fixedSize(horizontal: false, vertical: true)
              Spacer(minLength: 8)
              Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary).accessibilityHidden(true)
            }
            .foregroundStyle(.primary).padding(16).contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("appearance.wallpaper.open")
        }
      }
      #if os(iOS)
      ProfilePreferenceSection(title: copy("Иконка приложения", "App icon")) {
        NexusLiquidPanel(cornerRadius: 26) {
          NavigationLink {
            ProfileAppIconView(store: appIconStore)
          } label: {
            HStack(spacing: 14) {
              Image(appIconStore.currentChoice.previewAssetName)
                .resizable().scaledToFill().frame(width: 52, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
              VStack(alignment: .leading, spacing: 4) {
                Text(copy("Иконка приложения", "App icon")).font(.body.weight(.medium))
                Text(copy("Меняется на этом устройстве", "Changes on this device"))
                  .font(.caption).foregroundStyle(.secondary)
              }
              .fixedSize(horizontal: false, vertical: true)
              Spacer(minLength: 8)
              Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary).accessibilityHidden(true)
            }
            .foregroundStyle(.primary).padding(16).contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("appearance.appIcon.open")
        }
      }
      #endif
    }
    .navigationTitle(copy("Оформление", "Appearance"))
    .profileCompactNavigationTitle()
    .task { appIconStore.refresh() }
  }

  private func selectionCard(_ appearance: ProfileAppearance) -> some View {
    let selected = store.localPreferences.appearance == appearance
    return Button { store.setAppearance(appearance) } label: {
      HStack(spacing: 14) {
        Image(systemName: appearance.systemImage)
          .font(.system(size: 21, weight: .medium))
          .foregroundStyle(NexusColor.electricBlue)
          .frame(width: 42, height: 42)
          .background(NexusColor.electricBlue.opacity(0.12), in: RoundedRectangle(cornerRadius: 13))
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 4) {
          Text(ProfileSettingsCopy.appearance(appearance, locale: locale))
            .font(.body.weight(.medium)).foregroundStyle(.primary)
          Text(appearance == .dark
            ? copy("Глубокий фон и мягкое свечение", "Deep backgrounds and a soft glow")
            : copy("Светлый фон и лёгкое стекло", "Light backgrounds and delicate glass"))
            .font(.caption).foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 8)
        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
          .font(.system(size: 23)).foregroundStyle(selected ? NexusColor.electricBlue : Color.secondary.opacity(0.4))
          .accessibilityHidden(true)
      }
      .frame(minHeight: 56).padding(16).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(selected ? .isSelected : [])
    .accessibilityIdentifier("appearance.theme.\(appearance.rawValue)")
    .disabled(store.isPreferenceMutationRunning)
  }

  private var chatBackgroundSelection: NexusChatBackgroundSelection {
    NexusChatBackgroundPreferences.decode(chatBackgroundRawValue)
  }

  private func copy(_ russian: String, _ english: String) -> String {
    ProfileSettingsCopy.text(russian, english, locale: locale)
  }
}

public struct ProfileChatBackgroundView: View {
  @Environment(\.locale) private var locale
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  private func copy(_ russian: String, _ english: String) -> String {
    ProfileSettingsCopy.text(russian, english, locale: locale)
  }
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @AppStorage private var selectionRawValue: String
  @AppStorage private var customRevision: Int

  #if canImport(PhotosUI)
    @State private var gallerySelection: PhotosPickerItem?
  #endif
  @State private var customImageData: Data?
  @State private var isImporting = false
  @State private var importError: String?
  private let accountID: String?

  private var columns: [GridItem] {
    Array(repeating: GridItem(.flexible(), spacing: 12),
          count: dynamicTypeSize.isAccessibilitySize ? 1 : 2)
  }

  public init(accountID: String? = nil) {
    self.accountID = accountID
    _selectionRawValue = AppStorage(
      wrappedValue: NexusChatBackgroundSelection.automatic.rawValue,
      NexusChatBackgroundPreferences.selectionKey(accountID: accountID)
    )
    _customRevision = AppStorage(
      wrappedValue: 0,
      NexusChatBackgroundPreferences.customRevisionKey(accountID: accountID)
    )
  }

  public var body: some View {
    List {
      Section {
        NexusChatBackgroundArtwork(
          selection: selection,
          customImageData: customImageData
        )
        .frame(height: 330)
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .overlay {
          RoundedRectangle(cornerRadius: 24)
            .stroke(Color.primary.opacity(0.13), lineWidth: 1)
        }
        .overlay(alignment: .bottomLeading) {
          Label(ProfileSettingsCopy.background(selection, locale: locale), systemImage: "checkmark.circle.fill")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.black.opacity(0.42), in: Capsule())
            .padding(12)
        }
      }
      .listRowInsets(EdgeInsets(
        top: 12,
        leading: 16,
        bottom: 12,
        trailing: 16
      ))
      .listRowBackground(Color.clear)
      .listRowSeparator(.hidden)

      if let importError {
        Section {
          ProfileInlineNotice(
            message: importError,
            tint: NexusColor.danger,
            systemImage: "exclamationmark.triangle.fill"
          )
        }
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
      }

      Section(copy("Встроенные фоны", "Nexus wallpapers")) {
        LazyVGrid(columns: columns, spacing: 12) {
          ForEach(availableSelections) { option in
            backgroundTile(option)
          }
        }
        .padding(.vertical, 8)
      }

      Section {
        #if canImport(PhotosUI)
          PhotosPicker(selection: $gallerySelection, matching: .images) {
            Label(
              copy("Выбрать из галереи", "Choose from Photos"),
              systemImage: "photo.on.rectangle.angled"
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
          }
          .accessibilityLabel(copy("Выбрать из галереи", "Choose from Photos"))
          .accessibilityIdentifier("chat-background-gallery-picker")
          .disabled(isImporting)
          .onChange(of: gallerySelection) { _, item in
            guard let item else { return }
            Task { await importBackground(item) }
          }

          if isImporting {
            HStack(spacing: 10) {
              ProgressView().tint(NexusColor.loadingIndicator)
              Text(copy("Импортируем изображение…", "Importing image…"))
                .foregroundStyle(.secondary)
            }
          }
        #endif

        Button {
          select(.automatic)
        } label: {
          Label(copy("Менять автоматически по теме", "Match the current theme"), systemImage: "circle.lefthalf.filled")
        }
        .disabled(selection == .automatic)
      } footer: {
        Text(
          copy("Фон по теме меняется вместе с оформлением. Фотография из галереи хранится только на этом устройстве.",
               "The theme wallpaper follows your appearance. A photo from your library is stored only on this device.")
        )
      }
    }
    .profileGroupedListStyle()
    .navigationTitle(copy("Фон чатов", "Chat wallpaper"))
    .profileCompactNavigationTitle()
    .accessibilityIdentifier("profile-background-list")
    .task(id: customRevision) {
      let loaded = await NexusChatBackgroundImageStore.shared.load(
        accountID: accountID
      )
      customImageData = loaded
      if selection == .custom, loaded == nil {
        selectionRawValue = NexusChatBackgroundSelection.automatic.rawValue
      }
    }
  }

  private var selection: NexusChatBackgroundSelection {
    NexusChatBackgroundPreferences.decode(selectionRawValue)
  }

  private var availableSelections: [NexusChatBackgroundSelection] {
    var values: [NexusChatBackgroundSelection] =
      [.automatic] + NexusChatBackgroundSelection.bundledChoices
    if customImageData != nil {
      values.append(.custom)
    }
    return values
  }

  private func backgroundTile(
    _ option: NexusChatBackgroundSelection
  ) -> some View {
    Button {
      select(option)
    } label: {
      VStack(alignment: .leading, spacing: 0) {
        NexusChatBackgroundArtwork(
          selection: option,
          customImageData: customImageData
        )
        .frame(maxWidth: .infinity)
        .frame(height: 156)
        .clipped()
        .accessibilityHidden(true)

        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Text(ProfileSettingsCopy.background(option, locale: locale))
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(NexusColor.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
          if selection == option {
            Image(systemName: "checkmark.circle.fill")
              .font(.system(size: 20, weight: .semibold))
              .foregroundStyle(NexusColor.electricBlue)
              .accessibilityHidden(true)
          }
        }
        .padding(12)
        .frame(minHeight: NexusControlMetric.minimumTouch)
      }
      .background(.thinMaterial)
      .clipShape(RoundedRectangle(cornerRadius: 18))
      .overlay {
        RoundedRectangle(cornerRadius: 18)
          .stroke(
            selection == option
              ? NexusColor.electricBlue
              : Color.primary.opacity(0.12),
            lineWidth: selection == option ? 2 : 1
          )
      }
      .contentShape(RoundedRectangle(cornerRadius: 18))
    }
    .buttonStyle(.plain)
    .accessibilityLabel(ProfileSettingsCopy.background(option, locale: locale))
    .accessibilityAddTraits(selection == option ? .isSelected : [])
    .accessibilityIdentifier("profile-background-\(option.rawValue)")
  }

  private func select(_ value: NexusChatBackgroundSelection) {
    importError = nil
    withAnimation(
      reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.88)
    ) {
      selectionRawValue = value.rawValue
    }
  }

  #if canImport(PhotosUI)
    @MainActor
    private func importBackground(_ item: PhotosPickerItem) async {
      guard !isImporting else { return }
      isImporting = true
      importError = nil
      defer {
        isImporting = false
        gallerySelection = nil
      }

      do {
        guard let data = try await item.loadTransferable(type: Data.self) else {
          throw NexusChatBackgroundImageError.empty
        }
        let prepared = try await NexusChatBackgroundImageStore.shared.save(
          data,
          accountID: accountID
        )
        customImageData = prepared
        customRevision = customRevision == Int.max ? 0 : customRevision + 1
        select(.custom)
      } catch {
        importError = ProfileStore.userFacingMessage(for: error)
      }
    }
  #endif
}

public struct ProfileLanguageView: View {
  @Environment(\.locale) private var locale
  @Bindable private var store: ProfileStore

  public init(store: ProfileStore) { self.store = store }

  public var body: some View {
    ProfilePreferencesCanvas(identifier: "profile-language-scroll") {
      Text(copy("Выберите удобный язык. Настройка сохраняется для этого аккаунта.",
                "Choose your preferred language. This setting is saved for this account."))
        .font(.subheadline).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      ProfilePreferenceFeedback(store: store)
      ProfilePreferenceSection(title: copy("Язык интерфейса", "Interface language")) {
        NexusLiquidPanel(cornerRadius: 26) {
          VStack(spacing: 0) {
            ForEach(ProfileLanguage.allCases) { language in
              if language != ProfileLanguage.allCases.first { Divider().padding(.leading, 72) }
              languageButton(language)
            }
          }
        }
      }
    }
    .navigationTitle(copy("Язык", "Language"))
    .profileCompactNavigationTitle()
  }

  private func languageButton(_ language: ProfileLanguage) -> some View {
    let selected = store.localPreferences.language == language
    return Button { store.setLanguage(language) } label: {
      HStack(spacing: 14) {
        Text(language.rawValue.uppercased())
          .font(.system(size: 14, weight: .semibold, design: .rounded))
          .foregroundStyle(NexusColor.electricBlue)
          .frame(width: 42, height: 42)
          .background(NexusColor.electricBlue.opacity(0.12), in: RoundedRectangle(cornerRadius: 13))
          .accessibilityHidden(true)
        Text(language.title).font(.body.weight(.medium)).foregroundStyle(.primary)
          .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 8)
        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
          .font(.system(size: 23))
          .foregroundStyle(selected ? NexusColor.electricBlue : Color.secondary.opacity(0.4))
          .accessibilityHidden(true)
      }
      .frame(minHeight: 48).padding(16).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(selected ? .isSelected : [])
    .accessibilityIdentifier("profile-language-\(language.rawValue)")
    .disabled(store.isPreferenceMutationRunning)
  }

  private func copy(_ russian: String, _ english: String) -> String {
    ProfileSettingsCopy.text(russian, english, locale: locale)
  }
}

public struct ProfileDataSettingsView: View {
  @Environment(\.locale) private var locale
  @Bindable private var store: ProfileStore
  @State private var confirmsClearAll = false

  public init(store: ProfileStore) { self.store = store }

  public var body: some View {
    ProfilePreferencesCanvas(identifier: "profile-storage-scroll") {
      ProfilePreferenceFeedback(store: store)
      dataContent
    }
    .navigationTitle(copy("Данные и память", "Data and storage"))
    .profileCompactNavigationTitle()
    .toolbar {
      Button(action: store.loadDataSnapshot) {
        Image(systemName: "arrow.clockwise")
          .font(.system(size: 18, weight: .medium))
          .frame(minWidth: 44, minHeight: 44)
      }
      .disabled(isBusy || store.dataPhase == .loading)
      .accessibilityLabel(copy("Обновить объём данных", "Refresh storage usage"))
      .accessibilityIdentifier("profile-storage-refresh")
    }
    .task { if store.dataPhase == .idle { store.loadDataSnapshot() } }
    .alert(copy("Очистить доступные категории?", "Clear available categories?"),
           isPresented: $confirmsClearAll) {
      Button(copy("Отмена", "Cancel"), role: .cancel) {}
      Button(copy("Очистить", "Clear"), role: .destructive) {
        store.clearMessages()
        store.clearAllData()
      }
    } message: {
      Text(copy("Будут очищены только категории, отмеченные как доступные для очистки.",
                "Only categories marked as available to clear will be removed."))
    }
  }

  @ViewBuilder
  private var dataContent: some View {
    switch store.dataPhase {
    case .idle, .loading:
      NexusLiquidPanel(cornerRadius: 26) {
        VStack(alignment: .leading, spacing: 14) {
          ProgressView().tint(NexusColor.loadingIndicator)
          Text(copy("Считаем объём", "Calculating storage")).font(.headline)
          Text(copy("Проверяем доступные категории данных Nexus.", "Checking the available Nexus data categories."))
            .font(.subheadline).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(22)
      }
      .accessibilityIdentifier("profile-storage-loading")
    case .failed(let message):
      NexusLiquidPanel(cornerRadius: 26) {
        VStack(alignment: .leading, spacing: 12) {
          Image(systemName: "externaldrive.badge.exclamationmark")
            .font(.system(size: 28)).foregroundStyle(NexusColor.warning)
          Text(copy("Данные пока недоступны", "Storage is unavailable")).font(.headline)
          Text(ProfileSettingsCopy.notice(message, locale: locale)).font(.subheadline).foregroundStyle(.secondary)
          Button(copy("Повторить", "Try again"), action: store.loadDataSnapshot)
            .frame(minHeight: 44).buttonStyle(.borderedProminent).tint(NexusColor.electricBlue)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(22)
      }
    case .loaded:
      if let snapshot = store.dataSnapshot {
        storageSummary(snapshot)
        ProfilePreferenceSection(title: copy("Учтённые категории", "Measured categories")) {
          if snapshot.items.isEmpty {
            Text(copy("Пока нет категорий с измеренным объёмом.", "No measured categories are available yet."))
              .foregroundStyle(.secondary)
          }
          ForEach(snapshot.items) { item in
            NexusLiquidPanel(cornerRadius: 22) { dataRow(item) }
          }
        }
        if snapshot.items.contains(where: \.canClear) {
          Button(role: .destructive) { confirmsClearAll = true } label: {
            HStack(spacing: 10) {
              if store.isClearingAllData { ProgressView().tint(NexusColor.loadingIndicator) }
              Text(copy("Очистить доступные данные", "Clear available data"))
                .font(.body.weight(.semibold)).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 44).padding(.vertical, 6)
          }
          .buttonStyle(.bordered).disabled(isBusy)
          .accessibilityIdentifier("profile-storage-clear-all")
        }
      }
    }
  }

  private func storageSummary(_ snapshot: ProfileDataSnapshot) -> some View {
    NexusLiquidPanel(cornerRadius: 28) {
      VStack(alignment: .leading, spacing: 14) {
        Label(copy("Учтённые данные", "Measured data"), systemImage: "internaldrive")
          .font(.subheadline.weight(.medium)).foregroundStyle(NexusColor.electricBlue)
        Text(byteCount(snapshot.totalByteCount))
          .font(.largeTitle.weight(.bold).monospacedDigit())
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("profile-storage-total")
        usageBar(snapshot)
        Text(copy("Показаны только измеренные категории этого аккаунта. Размер приложения и остальные файлы сюда не входят.",
                  "Only measured categories for this account are shown. The app itself and other files are not included."))
          .font(.caption).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        Text(copy("Можно очистить: \(byteCount(ProfileStoragePresentation.clearableBytes(in: snapshot)))",
                  "Available to clear: \(byteCount(ProfileStoragePresentation.clearableBytes(in: snapshot)))"))
          .font(.subheadline.weight(.medium))
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("profile-storage-clearable")
      }.frame(maxWidth: .infinity, alignment: .leading).padding(22)
    }
  }

  private func usageBar(_ snapshot: ProfileDataSnapshot) -> some View {
    let measured = snapshot.items.filter { $0.byteCount > 0 }
    return GeometryReader { geometry in
      let usableWidth = max(0, geometry.size.width - CGFloat(max(0, measured.count - 1)) * 3)
      HStack(spacing: 3) {
        ForEach(measured) { item in
          Capsule().fill(categoryColor(item.category))
            .frame(width: usableWidth * CGFloat(ProfileStoragePresentation.fraction(item, in: snapshot)))
        }
      }
    }
    .frame(height: 10)
    .background(Color.primary.opacity(0.08), in: Capsule())
    .clipShape(Capsule()).accessibilityHidden(true)
  }

  private func dataRow(_ item: ProfileDataItem) -> some View {
    let title = ProfileSettingsCopy.category(item.category, locale: locale)
    return HStack(spacing: 14) {
      Image(systemName: item.category.systemImage)
        .font(.system(size: 19, weight: .medium))
        .foregroundStyle(categoryColor(item.category))
        .frame(width: 42, height: 42)
        .background(categoryColor(item.category).opacity(0.12), in: RoundedRectangle(cornerRadius: 13))
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 4) {
        Text(title).font(.body.weight(.medium))
        Text(byteCount(item.byteCount)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        if !item.canClear {
          Text(copy("Недоступно для очистки", "Cannot be cleared"))
            .font(.caption).foregroundStyle(.secondary)
        }
      }
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityElement(children: .combine)
      .accessibilityIdentifier("profile-storage-category-\(item.category.rawValue)")
      if item.canClear {
        Button(role: .destructive) {
          store.clearMessages()
          store.clearData(item.category)
        } label: {
          Group {
            if store.clearingDataCategories.contains(item.category) {
              ProgressView().tint(NexusColor.loadingIndicator).controlSize(.small)
            } else {
              Image(systemName: "trash").font(.system(size: 18))
            }
          }
          .frame(width: 44, height: 44).contentShape(Circle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(copy("Очистить \(title)", "Clear \(title)"))
        .accessibilityIdentifier("profile-storage-clear-\(item.category.rawValue)")
        .disabled(isBusy)
      }
    }.frame(minHeight: 58).padding(16)
  }

  private var isBusy: Bool {
    store.isClearingAllData || !store.clearingDataCategories.isEmpty
  }

  private func categoryColor(_ category: ProfileDataCategory) -> Color {
    switch category {
    case .messageCache: NexusColor.electricBlue
    case .chatCache: NexusColor.cyan
    case .temporaryFiles: .orange
    case .documentsAndMedia: .purple
    }
  }

  private func byteCount(_ value: Int64) -> String { ProfileSettingsCopy.byteCount(value, locale: locale) }
  private func copy(_ russian: String, _ english: String) -> String {
    ProfileSettingsCopy.text(russian, english, locale: locale)
  }
}

private struct ProfilePreferencesCanvas<Content: View>: View {
  let identifier: String
  @ViewBuilder var content: Content

  var body: some View {
    ZStack {
      NexusFormBackground()
      ScrollView {
        VStack(alignment: .leading, spacing: 24) { content }
          .frame(maxWidth: 620).frame(maxWidth: .infinity, alignment: .center)
          .padding(.horizontal, 16).padding(.top, 18).padding(.bottom, 32)
      }
      .scrollIndicators(.hidden)
      .accessibilityIdentifier(identifier)
    }
  }
}

private struct ProfilePreferenceSection<Content: View>: View {
  let title: String
  @ViewBuilder var content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(title).font(.headline).foregroundStyle(.secondary)
        .accessibilityAddTraits(.isHeader).padding(.horizontal, 6)
      content
    }
  }
}

private struct ProfilePreferenceFeedback: View {
  @Environment(\.locale) private var locale
  @Bindable var store: ProfileStore

  var body: some View {
    if let message = store.errorMessage ?? store.noticeMessage {
      NexusLiquidPanel(cornerRadius: 22) {
        HStack(alignment: .top, spacing: 12) {
          Image(systemName: store.errorMessage == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            .font(.system(size: 19)).foregroundStyle(store.errorMessage == nil ? NexusColor.success : NexusColor.danger)
            .padding(.top, 12).accessibilityHidden(true)
          Text(ProfileSettingsCopy.notice(message, locale: locale))
            .font(.subheadline).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
            .accessibilityIdentifier("profile-preference-feedback")
          Button(action: store.clearMessages) {
            Image(systemName: "xmark").font(.system(size: 14, weight: .semibold)).frame(width: 44, height: 44)
          }
          .buttonStyle(.plain)
          .accessibilityLabel(ProfileSettingsCopy.text("Закрыть уведомление", "Dismiss notice", locale: locale))
        }.padding(12)
      }
    }
  }
}

public struct ProfileQRCodeView: View {
  @Environment(\.locale) private var locale

  private func copy(_ russian: String, _ english: String) -> String {
    ProfileSettingsCopy.text(russian, english, locale: locale)
  }
  @Bindable private var store: ProfileStore

  public init(store: ProfileStore) {
    self.store = store
  }

  public var body: some View {
    ZStack {
      NexusAmbientBackground()
      ScrollView {
        qrContent
          .frame(maxWidth: 560)
          .frame(maxWidth: .infinity)
          .padding(NexusSpacing.md)
      }
      .scrollIndicators(.hidden)
    }
    .navigationTitle(copy("QR-код", "QR code"))
    .profileCompactNavigationTitle()
    .task {
      if store.qrCodePhase == .idle { store.loadQRCode() }
    }
  }

  @ViewBuilder
  private var qrContent: some View {
    switch store.qrCodePhase {
    case .idle, .loading:
      ProfileStatusPanel(
        title: copy("Создаём QR-код", "Creating QR code"),
        message: copy("Получаем защищённую ссылку профиля с сервера", "Loading your secure profile link"),
        systemImage: "qrcode",
        showsProgress: true
      )
    case .failed(let message):
      ProfileStatusPanel(
        title: copy("QR-код недоступен", "QR code unavailable"),
        message: message,
        systemImage: "qrcode",
        retry: store.loadQRCode
      )
    case .loaded:
      if let value = store.qrCode {
        VStack(spacing: NexusSpacing.lg) {
          NexusGlassSurface(cornerRadius: NexusRadius.panel) {
            VStack(spacing: NexusSpacing.md) {
              if let profile = store.profile {
                ProfileAvatar(
                  url: profile.avatarURL,
                  displayName: profile.displayName,
                  size: 68
                )
              }
              ProfileQRCodeImage(payload: value)
                .frame(width: 250, height: 250)
                .padding(NexusSpacing.md)
                .background(
                  .white,
                  in: RoundedRectangle(
                    cornerRadius: NexusRadius.control,
                    style: .continuous
                  )
                )
                .accessibilityLabel(copy("QR-код профиля", "Profile QR code"))
              Text(store.profile?.displayName ?? "Nexus")
                .font(.title2.bold())
              if let username = store.profile?.username,
                !username.isEmpty
              {
                Text("@\(username)")
                  .font(.subheadline.weight(.semibold))
                  .foregroundStyle(NexusColor.cyan)
              }
              Text(copy("Отсканируйте код, чтобы открыть профиль в Nexus", "Scan this code to open the profile in Nexus"))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(NexusSpacing.lg)
          }

          ShareLink(item: value.value) {
            Label(copy("Поделиться профилем", "Share profile"), systemImage: "square.and.arrow.up")
              .frame(maxWidth: .infinity)
              .frame(minHeight: NexusControlMetric.regularHeight)
          }
          .buttonStyle(.borderedProminent)
          .tint(NexusColor.electricBlue)

          Text(value.value)
            .font(.caption.monospaced())
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
            .multilineTextAlignment(.center)
            .accessibilityLabel(copy("Ссылка профиля", "Profile link"))
        }
      }
    }
  }
}

public struct ProfileTwoFactorSetupView: View {
  @Environment(\.locale) private var locale

  private func copy(_ russian: String, _ english: String) -> String {
    ProfileSettingsCopy.text(russian, english, locale: locale)
  }
  @Bindable private var store: ProfileStore
  @State private var code = ""
  @State private var revealsSecret = false

  public init(store: ProfileStore) {
    self.store = store
  }

  public var body: some View {
    List {
      Section {
        Label {
          Text(
            copy("После подключения вход потребует шестизначный код из приложения-аутентификатора.", "Once enabled, signing in requires a six-digit code from your authenticator app.")
          )
        } icon: {
          Image(systemName: "checkmark.shield.fill")
            .foregroundStyle(.green)
        }
      }

      if let setup = store.twoFactorSetup {
        Section(copy("Ключ настройки", "Setup key")) {
          ProfileTOTPQRCodeImage(value: setup.provisioningURL.absoluteString)
            .frame(width: 220, height: 220)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .accessibilityLabel(copy("QR-код для приложения-аутентификатора", "QR code for your authenticator app"))

          HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(revealsSecret ? setup.secret : String(repeating: "•", count: 16))
              .font(.body.monospaced())
              .textSelection(.enabled)
              .lineLimit(2)
              .frame(maxWidth: .infinity, alignment: .leading)
              .privacySensitive()
            Button(revealsSecret ? copy("Скрыть", "Hide") : copy("Показать", "Show")) {
              revealsSecret.toggle()
            }
            .buttonStyle(.borderless)
          }

          Link(destination: setup.provisioningURL) {
            Label(copy("Открыть в аутентификаторе", "Open in authenticator"), systemImage: "arrow.up.forward.app")
          }
        }

        Section(copy("Подтверждение", "Confirmation")) {
          twoFactorCodeField

          Button {
            store.enableTwoFactor(code: code)
          } label: {
            HStack {
              Text(copy("Включить защиту", "Enable protection"))
              Spacer()
              if store.isTwoFactorMutationRunning {
                ProgressView().controlSize(.small)
              }
            }
          }
          .disabled(
            store.isTwoFactorMutationRunning
              || (try? ProfileTwoFactorPolicy.code(code)) == nil
          )
        }
      } else {
        Section {
          Button {
            store.beginTwoFactorSetup()
          } label: {
            HStack {
              Text(copy("Создать ключ настройки", "Create setup key"))
              Spacer()
              if store.isTwoFactorMutationRunning {
                ProgressView().controlSize(.small)
              }
            }
          }
          .disabled(store.isTwoFactorMutationRunning)
        } footer: {
          Text(
            copy("Ключ показывается только на этом экране и не сохраняется на устройстве.", "The key is only shown on this screen and is not saved on this device.")
          )
        }
      }

      if let message = store.twoFactorMessage {
        Section {
          Label(
            ProfileSettingsCopy.notice(message, locale: locale),
            systemImage: store.twoFactorMessageIsError
              ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
          )
          .foregroundStyle(store.twoFactorMessageIsError ? .red : .green)
        }
      }
    }
    .profileGroupedListStyle()
    .navigationTitle(copy("Двухэтапная проверка", "Two-step verification"))
    .profileCompactNavigationTitle()
    .onDisappear {
      store.discardTwoFactorSetup()
      code = ""
      revealsSecret = false
    }
  }

  @ViewBuilder
  private var twoFactorCodeField: some View {
    #if os(iOS)
      TextField(copy("6-значный код", "6-digit code"), text: $code)
        .keyboardType(.numberPad)
        .textContentType(.oneTimeCode)
        .onChange(of: code) { _, value in
          code = String(value.filter(\.isNumber).prefix(6))
        }
    #else
      TextField(copy("6-значный код", "6-digit code"), text: $code)
        .onChange(of: code) { _, value in
          code = String(value.filter(\.isNumber).prefix(6))
        }
    #endif
  }
}

private struct ProfileTOTPQRCodeImage: View {
  let value: String

  var body: some View {
    Group {
      if let image = Self.generatedImage(value: value) {
        image.interpolation(.none).resizable().scaledToFit()
      } else {
        Image(systemName: "qrcode")
          .resizable()
          .scaledToFit()
          .foregroundStyle(.black)
          .padding(32)
      }
    }
    .padding(14)
    .background(.white, in: RoundedRectangle(cornerRadius: 18))
    .privacySensitive()
  }

  private static func generatedImage(value: String) -> Image? {
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(value.utf8)
    filter.correctionLevel = "M"
    guard
      let output = filter.outputImage?.transformed(
        by: CGAffineTransform(scaleX: 10, y: 10)
      ),
      let cgImage = CIContext(options: [.useSoftwareRenderer: false])
        .createCGImage(output, from: output.extent)
    else { return nil }
    return Image(decorative: cgImage, scale: 1)
  }
}

private struct ProfileQRCodeImage: View {
  let payload: ProfileQRCode

  var body: some View {
    // Render only the locally generated code for the validated payload.
    // An opaque server bitmap cannot prove that it contains the same URL.
    generated
  }

  @ViewBuilder
  private var generated: some View {
    if let image = Self.generatedImage(value: payload.value) {
      image.interpolation(.none).resizable().scaledToFit()
    } else {
      Image(systemName: "qrcode")
        .resizable()
        .scaledToFit()
        .foregroundStyle(.black)
        .padding(32)
    }
  }

  private static func generatedImage(value: String) -> Image? {
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(value.utf8)
    filter.correctionLevel = "M"
    guard
      let output = filter.outputImage?.transformed(
        by: CGAffineTransform(scaleX: 10, y: 10)
      ),
      let cgImage = CIContext(options: [.useSoftwareRenderer: false])
        .createCGImage(output, from: output.extent)
    else { return nil }
    return Image(decorative: cgImage, scale: 1)
  }
}

public struct ProfileSubscriptionsView: View {
  @Environment(\.locale) private var locale
  @Environment(\.openURL) private var openURL
  @Bindable private var store: ProfileStore

  public init(store: ProfileStore) {
    self.store = store
  }

  public var body: some View {
    List {
      localMessage
      subscriptionStatus
      productContent
    }
    .profileGroupedListStyle()
    .navigationTitle("Подписки Nexus")
    .profileCompactNavigationTitle()
    .task {
      if store.entitlementsPhase == .idle { store.loadEntitlements() }
      if store.billingPhase == .idle { store.loadBillingProducts() }
    }
    .onChange(of: store.checkoutURL) { _, url in
      guard let url else { return }
      openURL(url) { accepted in
        if !accepted {
          store.presentLocalError("Не удалось открыть страницу оплаты")
        }
        store.consumeCheckoutURL()
      }
    }
  }

  @ViewBuilder
  private var subscriptionStatus: some View {
    switch store.entitlementsPhase {
    case .idle, .loading:
      ProfileStatusPanel(
        title: "Проверяем подписку",
        message: "Получаем актуальные права и лимиты Nexus",
        systemImage: "sparkles",
        showsProgress: true
      )
    case .failed(let message):
      ProfileStatusPanel(
        title: "Статус недоступен",
        message: message,
        systemImage: "exclamationmark.shield.fill",
        retry: store.refreshEntitlements
      )
    case .loaded:
      if let value = store.entitlements {
        Section("Текущий план") {
          VStack(alignment: .leading, spacing: NexusSpacing.md) {
            Label(
              value.plan.title,
              systemImage: entitlementPlanIcon(value.plan)
            )
            .font(.title2.bold())
            .foregroundStyle(NexusColor.electricBlue)
            if value.maximumFileSizeBytes > 0 {
              entitlementMetric(
                "Максимальный файл",
                ByteCountFormatter.string(
                  fromByteCount: value.maximumFileSizeBytes,
                  countStyle: .file
                )
              )
            }
            if value.maximumBioLength > 0 {
              entitlementMetric(
                "Описание профиля",
                "до \(value.maximumBioLength) символов"
              )
            }
            if let expiresAt = value.expiresAt {
              entitlementMetric(
                "Действует до",
                expiresAt.formatted(date: .abbreviated, time: .omitted)
              )
            }
            if !value.enabledCapabilities.isEmpty {
              Divider().overlay(NexusColor.separator)
              Text("Доступные возможности")
                .font(.subheadline.weight(.semibold))
              ForEach(value.enabledCapabilities.sorted(), id: \.self) {
                capability in
                Label(capabilityTitle(capability), systemImage: "checkmark.circle.fill")
                  .font(.footnote)
                  .foregroundStyle(NexusColor.success)
              }
            } else if value.maximumFileSizeBytes == 0,
              value.maximumBioLength == 0
            {
              Text("Для этого аккаунта не указаны отдельные возможности или лимиты.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.vertical, NexusSpacing.xs)
        }
      }
    }
  }

  @ViewBuilder
  private var productContent: some View {
    switch store.billingPhase {
    case .idle, .loading:
      ProfileInlineNotice(
        message: "Загружаем доступные планы…",
        tint: NexusColor.cyan,
        systemImage: "cart.fill"
      )
    case .failed(let message):
      ProfileInlineNotice(
        message: "Каталог планов недоступен: \(message)",
        tint: NexusColor.warning,
        systemImage: "cart.badge.questionmark"
      )
    case .loaded:
      if store.billingProducts.isEmpty {
        ProfileInlineNotice(
          message: "Сейчас нет доступных планов для покупки. Активный тариф продолжает работать.",
          tint: NexusColor.warning,
          systemImage: "cart.badge.questionmark"
        )
      } else {
        Section("Доступные планы") {
          ForEach(store.billingProducts) { product in
            VStack(alignment: .leading, spacing: NexusSpacing.sm) {
              Label(product.title, systemImage: "cart.fill")
                .font(.headline)
              if let details = product.details {
                Text(details)
                  .font(.subheadline)
                  .foregroundStyle(.secondary)
              }
              if product.priceText != nil || product.billingPeriod != nil {
                HStack(spacing: NexusSpacing.xs) {
                  if let price = product.priceText {
                    Text(price).fontWeight(.semibold)
                  }
                  if let period = product.billingPeriod {
                    Text(period).foregroundStyle(.secondary)
                  }
                }
                .font(.subheadline)
              }
              Text("Состав возможностей и лимиты подтверждаются сервером после активации.")
                .font(.footnote)
                .foregroundStyle(.secondary)
              if store.capabilities.webCheckout.isAvailable {
                Button {
                  store.createSubscriptionCheckout(product)
                } label: {
                  if store.isCreatingCheckout {
                    ProgressView().tint(NexusColor.loadingIndicator).controlSize(.small)
                  } else {
                    Text("Перейти к оформлению")
                  }
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.isCreatingCheckout)
              } else if let reason = store.capabilities
                .webCheckout.unavailableReason
              {
                Label(ProfileSettingsCopy.notice(reason, locale: locale), systemImage: "lock.fill")
                  .font(.footnote)
                  .foregroundStyle(.secondary)
              }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, NexusSpacing.xs)
          }
        }
      }
    }
  }

  private func entitlementMetric(_ title: String, _ value: String) -> some View {
    HStack(alignment: .firstTextBaseline) {
      Text(title).foregroundStyle(.secondary)
      Spacer()
      Text(value).multilineTextAlignment(.trailing)
    }
    .font(.footnote)
    .accessibilityElement(children: .combine)
  }

  private func entitlementPlanIcon(_ plan: ProfileSubscriptionPlan) -> String {
    switch plan {
    case .free: "checkmark.shield.fill"
    case .plus, .businessCreator: "sparkles"
    case .unverified: "questionmark.shield.fill"
    }
  }

  private func capabilityTitle(_ value: String) -> String {
    switch value {
    case "animated_avatar": "Анимированный аватар"
    case "hidden_chats": "Скрытые чаты"
    case "individual_chat_lock": "Блокировка отдельных чатов"
    case "public_page": "Публичная страница канала"
    case "subscriber_stats": "Статистика подписчиков"
    case "paid_private_channels": "Платные приватные каналы"
    case "broadcasts": "Рассылки"
    case "team_roles": "Командные роли"
    case "branded_profile": "Брендированный профиль"
    case "scheduled_posts": "Отложенные публикации"
    case "autoposting": "Автопостинг"
    case "custom_channel_link": "Своя ссылка канала"
    case "advanced_analytics": "Расширенная аналитика"
    default: value.replacingOccurrences(of: "_", with: " ").capitalized
    }
  }

  @ViewBuilder
  private var localMessage: some View {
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
}

public struct ProfileAppLockView: View {
  @Environment(\.locale) private var locale

  private func copy(_ russian: String, _ english: String) -> String {
    ProfileSettingsCopy.text(russian, english, locale: locale)
  }
  @Bindable private var store: ProfileStore
  @State private var pin = ""
  @State private var confirmation = ""

  public init(store: ProfileStore) {
    self.store = store
  }

  public var body: some View {
    List {
      localMessage
      Section {
        ProfileInlineNotice(
          message:
            copy("Код-пароль защищает аккаунт, а Face ID или Touch ID можно отдельно включить только на этом устройстве.", "A passcode protects your account. Face ID or Touch ID can also be enabled on this device."),
          tint: NexusColor.electricBlue,
          systemImage: "faceid"
        )
      }
      .listRowBackground(Color.clear)
      .listRowSeparator(.hidden)
      lockContent
    }
    .profileGroupedListStyle()
    .navigationTitle(copy("Код-пароль", "Passcode"))
    .profileCompactNavigationTitle()
    .task {
      if store.appLockPhase == .idle { store.loadAppLockState() }
    }
    .onChange(of: store.appLockState) { _, _ in
      pin = ""
      confirmation = ""
      if store.appLockState?.isEnabled == false,
        let userID = store.profile?.userID.rawValue
      {
        ProfileAppLockLocalPolicy.setBiometricsEnabled(
          false,
          for: userID
        )
      }
    }
  }

  @ViewBuilder
  private var lockContent: some View {
    switch store.appLockPhase {
    case .idle, .loading:
      ProfileStatusPanel(
        title: copy("Проверяем защиту", "Checking protection"),
        message: copy("Получаем состояние код-пароля", "Loading passcode status"),
        systemImage: "lock.shield.fill",
        showsProgress: true
      )
    case .failed(let message):
      ProfileStatusPanel(
        title: copy("Защита недоступна", "Protection unavailable"),
        message: message,
        systemImage: "lock.trianglebadge.exclamationmark",
        retry: store.loadAppLockState
      )
    case .loaded:
      if let state = store.appLockState {
        Section(copy("Защита приложения", "App protection")) {
          VStack(alignment: .leading, spacing: NexusSpacing.md) {
            Label(
              state.isEnabled ? copy("Код-пароль включён", "Passcode enabled") : copy("Код-пароль выключен", "Passcode disabled"),
              systemImage: state.isEnabled ? "lock.fill" : "lock.open.fill"
            )
            .font(.title3.bold())
            .foregroundStyle(
              state.isEnabled
                ? NexusColor.success : .secondary)

            if state.isEnabled,
              let userID = store.profile?.userID.rawValue
            {
              Toggle(
                copy("Face ID / Touch ID на этом устройстве", "Face ID / Touch ID on this device"),
                isOn: Binding(
                  get: {
                    ProfileAppLockLocalPolicy
                      .biometricsEnabled(for: userID)
                  },
                  set: { enabled in
                    ProfileAppLockLocalPolicy
                      .setBiometricsEnabled(
                        enabled,
                        for: userID
                      )
                  }
                )
              )
              .tint(NexusColor.electricBlue)
              .accessibilityHint(
                copy("Биометрия используется только для локальной разблокировки Nexus", "Biometrics are only used to unlock Nexus on this device")
              )
            }

            pinField(
              state.isEnabled ? copy("Текущий код", "Current passcode") : copy("Новый код (4 или 6 цифр)", "New passcode (4 or 6 digits)"),
              text: $pin,
              accessibilityLabel: state.isEnabled
                ? copy("Текущий код-пароль", "Current passcode") : copy("Новый код-пароль", "New passcode")
            )

            if !state.isEnabled {
              pinField(
                copy("Повторите код", "Confirm passcode"),
                text: $confirmation,
                accessibilityLabel: copy("Повтор нового код-пароля", "Confirm new passcode")
              )
            }

            if state.isEnabled {
              Button(role: .destructive) {
                store.disableAppLock(pin: pin)
              } label: {
                Label(copy("Отключить код-пароль", "Disable passcode"), systemImage: "lock.open.fill")
                  .frame(maxWidth: .infinity)
                  .frame(minHeight: NexusControlMetric.minimumTouch)
              }
              .buttonStyle(.bordered)
              .disabled(store.isAppLockMutationRunning || !validPIN(pin))
            } else {
              Button {
                store.setAppLockPIN(pin)
              } label: {
                if store.isAppLockMutationRunning {
                  ProgressView().tint(NexusColor.loadingIndicator).controlSize(.small)
                } else {
                  Text(copy("Включить код-пароль", "Enable passcode"))
                }
              }
              .buttonStyle(.borderedProminent)
              .disabled(
                store.isAppLockMutationRunning
                  || !validPIN(pin)
                  || pin != confirmation
              )
            }
          }
          .padding(.vertical, NexusSpacing.xs)
        }
      }
    }
  }

  private func validPIN(_ value: String) -> Bool {
    (try? ProfilePINPolicy.validate(value)) != nil
  }

  @ViewBuilder
  private func pinField(
    _ title: String,
    text: Binding<String>,
    accessibilityLabel: String
  ) -> some View {
    #if os(iOS)
      SecureField(title, text: text)
        .keyboardType(.numberPad)
        .textContentType(.password)
        .textFieldStyle(.roundedBorder)
        .privacySensitive()
        .accessibilityLabel(accessibilityLabel)
    #else
      SecureField(title, text: text)
        .textFieldStyle(.roundedBorder)
        .privacySensitive()
        .accessibilityLabel(accessibilityLabel)
    #endif
  }

  @ViewBuilder
  private var localMessage: some View {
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
}

public struct PrivacyVisibilityPickerView: View {
  @Environment(\.locale) private var locale

  private func copy(_ russian: String, _ english: String) -> String {
    ProfileSettingsCopy.text(russian, english, locale: locale)
  }
  @Bindable private var store: ProfileStore
  private let category: PrivacyCategory

  public init(store: ProfileStore, category: PrivacyCategory) {
    self.store = store
    self.category = category
  }

  public var body: some View {
    List {
      Section {
        ProfileInlineNotice(
          message: explanation,
          tint: NexusColor.violet,
          systemImage: category.systemImage
        )
      }
      .listRowBackground(Color.clear)
      .listRowSeparator(.hidden)
      Section(copy("Кто может видеть", "Who can see this")) {
        ForEach(category.allowedValues, id: \.self) { visibility in
          Button {
            store.updatePrivacy(
              .visibility(category: category, value: visibility)
            )
          } label: {
            HStack {
              Text(ProfileSettingsCopy.visibility(visibility, locale: locale))
                .font(.body)
                .foregroundStyle(.primary)
              Spacer()
              if store.privacy?[category] == visibility {
                Image(systemName: "checkmark")
                  .font(.body.weight(.semibold))
                  .foregroundStyle(NexusColor.electricBlue)
              }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .disabled(store.isPrivacyMutationRunning)
          .disabled(
            store.privacyPhase != .loaded
              || store.privacy == nil
          )
          .accessibilityValue(
            store.privacy?[category] == visibility
              ? copy("Выбрано", "Selected") : copy("Не выбрано", "Not selected")
          )
        }
      }
      if store.isPrivacyMutationRunning {
        Section {
          HStack(spacing: NexusSpacing.sm) {
            ProgressView().tint(NexusColor.loadingIndicator).controlSize(.small)
            Text(copy("Сохраняем на сервере…", "Saving changes…"))
              .font(.footnote)
              .foregroundStyle(.secondary)
          }
        }
      }
    }
    .profileGroupedListStyle()
    .navigationTitle(ProfileSettingsCopy.privacyCategory(category, locale: locale))
    .profileCompactNavigationTitle()
  }

  private var explanation: String {
    switch category {
    case .lastSeen: copy("Кто увидит время вашей последней активности.", "Who can see when you were last active.")
    case .profilePhoto: copy("Кто увидит основное фото и историю фотографий профиля.", "Who can see your current and previous profile photos.")
    case .bio: copy("Кто увидит раздел «О себе».", "Who can see your About information.")
    case .status: copy("Кто увидит ваш текущий статус.", "Who can see your current status.")
    case .calls: copy("Кто сможет звонить вам через Nexus.", "Who can call you on Nexus.")
    case .groups: copy("Кто сможет добавлять вас в группы и чаты.", "Who can add you to groups and chats.")
    case .readReceipts: copy("Кто получит подтверждение прочтения сообщений.", "Who can see when you have read a message.")
    }
  }
}

public struct ProfileBlockedUsersView: View {
  @Environment(\.locale) private var locale

  private func copy(_ russian: String, _ english: String) -> String {
    ProfileSettingsCopy.text(russian, english, locale: locale)
  }
  @Bindable private var store: ProfileStore

  public init(store: ProfileStore) {
    self.store = store
  }

  public var body: some View {
    List {
      blockedContent
    }
    .profileGroupedListStyle()
    .navigationTitle(copy("Чёрный список", "Blocked people"))
    .profileCompactNavigationTitle()
    .task {
      if store.blockedUsersPhase == .idle { store.loadBlockedUsers() }
    }
  }

  @ViewBuilder
  private var blockedContent: some View {
    switch store.blockedUsersPhase {
    case .idle, .loading:
      ProfileStatusPanel(
        title: copy("Загружаем список", "Loading list"),
        message: copy("Получаем заблокированных пользователей", "Loading blocked people"),
        systemImage: "person.crop.circle.badge.minus",
        showsProgress: true
      )
    case .failed(let message):
      ProfileStatusPanel(
        title: copy("Список недоступен", "List unavailable"),
        message: message,
        systemImage: "person.crop.circle.badge.exclamationmark",
        retry: store.loadBlockedUsers
      )
    case .loaded:
      if store.blockedUsers.isEmpty {
        ProfileStatusPanel(
          title: copy("Список пуст", "No blocked people"),
          message: copy("Заблокированных пользователей нет", "No blocked people"),
          systemImage: "checkmark.shield.fill"
        )
      } else {
        Section {
          ForEach(store.blockedUsers) { user in
            HStack(spacing: NexusSpacing.sm) {
              ProfileAvatar(
                url: user.avatarURL,
                displayName: user.displayName,
                size: 46
              )
              VStack(alignment: .leading, spacing: NexusSpacing.xxs) {
                Text(user.displayName).font(.body.weight(.semibold))
                Text("@\(user.username)")
                  .font(.caption)
                  .foregroundStyle(.secondary)
              }
              Spacer()
              Button(copy("Разблокировать", "Unblock")) {
                store.unblockUser(user)
              }
              .buttonStyle(.bordered)
              .disabled(
                store.unblockingUserIDs.contains(
                  user.userID.rawValue
                )
              )
            }
            .frame(minHeight: 58)
            .accessibilityElement(children: .contain)
          }
        }
      }
    }
  }
}
