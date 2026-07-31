import Foundation
import NexusDesignSystem
import NexusMascot
import Observation
import SwiftUI

#if canImport(PhotosUI)
  import PhotosUI
  import UniformTypeIdentifiers
#endif

enum ProfileSuggestedAvatarError: LocalizedError, Equatable {
  case missingResource(String)
  case unreadableResource(String)

  var errorDescription: String? {
    switch self {
    case .missingResource:
      "Встроенный аватар не найден"
    case .unreadableResource:
      "Не удалось прочитать встроенный аватар"
    }
  }
}

struct ProfileSuggestedAvatar: Identifiable, Equatable, Sendable {
  let id: String
  let title: String

  var resourceName: String { "\(id)_256x256" }
  var fileName: String { "nexi_\(id).png" }

  func resourceURL(in bundle: Bundle = .module) -> URL? {
    bundle.url(
      forResource: resourceName,
      withExtension: "png",
      subdirectory: "SuggestedAvatars"
    ) ?? bundle.url(forResource: resourceName, withExtension: "png")
  }

  func makeUpload(in bundle: Bundle = .module) throws -> AvatarUpload {
    guard let url = resourceURL(in: bundle) else {
      throw ProfileSuggestedAvatarError.missingResource(resourceName)
    }
    let data: Data
    do {
      data = try Data(contentsOf: url, options: .mappedIfSafe)
    } catch {
      throw ProfileSuggestedAvatarError.unreadableResource(resourceName)
    }
    return try AvatarUpload(
      data: data,
      fileName: fileName,
      mediaType: .png
    )
  }

  static let all: [Self] = [
    Self(id: "01_wave", title: "Привет"),
    Self(id: "02_wizard", title: "Волшебник"),
    Self(id: "03_surprised", title: "Удивление"),
    Self(id: "04_love", title: "Влюблённый"),
    Self(id: "05_thumbs_up", title: "Лайк"),
    Self(id: "06_cool", title: "Крутой"),
    Self(id: "07_with_phone", title: "С телефоном"),
    Self(id: "08_thinking", title: "Размышляет"),
    Self(id: "09_gamer", title: "Геймер"),
    Self(id: "10_artist", title: "Художник"),
    Self(id: "11_musician", title: "Музыкант"),
    Self(id: "12_graduate", title: "Выпускник"),
    Self(id: "13_reader", title: "Читатель"),
    Self(id: "14_coffee_break", title: "Перерыв на кофе"),
    Self(id: "15_laptop", title: "За ноутбуком"),
    Self(id: "16_business", title: "Деловой"),
    Self(id: "17_detective", title: "Детектив"),
    Self(id: "18_photographer", title: "Фотограф"),
    Self(id: "19_chef", title: "Шеф-повар"),
    Self(id: "20_traveler", title: "Путешественник"),
    Self(id: "21_beach", title: "На пляже"),
    Self(id: "22_winter", title: "Зима"),
    Self(id: "23_sleep", title: "Сон"),
    Self(id: "24_hugging_toy", title: "С игрушкой"),
    Self(id: "25_superhero", title: "Супергерой"),
    Self(id: "26_pirate", title: "Пират"),
    Self(id: "27_astronaut", title: "Астронавт"),
    Self(id: "28_party", title: "Вечеринка"),
    Self(id: "29_birthday_cake", title: "День рождения"),
    Self(id: "30_with_heart", title: "С сердцем"),
    Self(id: "31_crying", title: "Плачет"),
    Self(id: "32_angry", title: "Сердится"),
    Self(id: "33_star_eyes", title: "Звёздные глаза"),
    Self(id: "34_meditation", title: "Медитация"),
    Self(id: "35_money", title: "С деньгами"),
    Self(id: "36_lucky_charm", title: "На удачу"),
    Self(id: "37_night_coder", title: "Ночной кодер"),
    Self(id: "38_shh", title: "Тише"),
    Self(id: "39_from_car", title: "В машине"),
    Self(id: "40_paper_plane", title: "Бумажный самолётик"),
    Self(id: "41_runner", title: "Бегун"),
    Self(id: "42_singer", title: "Певец"),
    Self(id: "43_with_cat", title: "С котиком"),
    Self(id: "44_with_bunny", title: "С кроликом"),
    Self(id: "45_gardener", title: "Садовник"),
    Self(id: "46_inventor", title: "Изобретатель"),
    Self(id: "47_telescope", title: "Телескоп"),
    Self(id: "48_penguin", title: "Пингвин"),
    Self(id: "49_cat", title: "Кот"),
    Self(id: "50_frog", title: "Лягушка"),
    Self(id: "51_panda", title: "Панда"),
    Self(id: "52_otter", title: "Выдра"),
    Self(id: "53_robot", title: "Робот"),
    Self(id: "54_sloth", title: "Ленивец"),
    Self(id: "55_ninja", title: "Ниндзя"),
  ]
}

enum ProfileAvatarPickerMetrics {
  static let regularAvatarSize: CGFloat = 82
  static let accessibilityAvatarSize: CGFloat = 104
  static let regularMinimumCellWidth: CGFloat = 102
  static let accessibilityMinimumCellWidth: CGFloat = 136
  static let cardRadius: CGFloat = 22
  static let previewHeight: CGFloat = 204
  static let previewAvatarSize: CGFloat = 148
}

enum ProfileAvatarPickerCopy {
  static let collectionTitle = "Nexi и друзья"
  static let previewPrompt = "Выберите образ"

  static func previewTitle(for avatar: ProfileSuggestedAvatar?) -> String {
    avatar?.title ?? previewPrompt
  }
}

struct ProfileAvatarPickerView: View {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityReduceTransparency)
  private var reduceTransparency
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.dismiss) private var dismiss
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  @Bindable private var store: ProfileStore
  @State private var selectedAvatarID: String?

  #if canImport(PhotosUI)
    @State private var librarySelection: PhotosPickerItem?
  #endif

  init(store: ProfileStore) {
    self.store = store
  }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 24) {
          if let error = store.errorMessage {
            errorNotice(error)
          }

          avatarPreviewStage

          #if canImport(PhotosUI)
            libraryPicker
          #endif

          suggestedAvatarSection
        }
        .frame(maxWidth: 680)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .padding(.top, 18)
        .padding(.bottom, 24)
      }
      .background(pickerBackground.ignoresSafeArea())
      .safeAreaInset(edge: .bottom) {
        confirmationBar
      }
      .navigationTitle("Фото профиля")
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Закрыть") { dismiss() }
            .disabled(store.isProfileMutationRunning)
        }
      }
    }
    .interactiveDismissDisabled(store.isProfileMutationRunning)
  }

  #if canImport(PhotosUI)
    private var libraryPicker: some View {
      let cardFillOpacity = colorScheme == .dark ? 0.08 : 0.045
      return PhotosPicker(selection: $librarySelection, matching: .images) {
        HStack(spacing: 14) {
          Image(systemName: "photo.on.rectangle.angled")
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 42, height: 42)
            .background(NexusColor.electricBlue, in: Circle())
            .accessibilityHidden(true)

          VStack(alignment: .leading, spacing: 2) {
            Text("Выбрать своё фото")
              .font(.body.weight(.semibold))
              .foregroundStyle(.primary)
            Text("Из медиатеки устройства")
              .font(.subheadline)
              .foregroundStyle(.secondary)
          }

          Spacer(minLength: 8)
          Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 70)
        .background(
          Color.primary.opacity(cardFillOpacity),
          in: RoundedRectangle(
            cornerRadius: ProfileAvatarPickerMetrics.cardRadius,
            style: .continuous
          )
        )
        .contentShape(
          RoundedRectangle(
            cornerRadius: ProfileAvatarPickerMetrics.cardRadius,
            style: .continuous
          )
        )
      }
      .buttonStyle(NexusLiquidPressStyle())
      .disabled(store.isProfileMutationRunning)
      .onChange(of: librarySelection) { _, item in
        guard let item else { return }
        Task { await importAvatar(item) }
      }
      .accessibilityIdentifier("profile.avatar.library")
    }
  #endif

  private var avatarPreviewStage: some View {
    let avatar = selectedAvatar
    let label = ProfileAvatarPickerCopy.previewTitle(for: avatar)

    return VStack(spacing: 10) {
      ZStack {
        RoundedRectangle(
          cornerRadius: ProfileAvatarPickerMetrics.cardRadius,
          style: .continuous
        )
        .fill(
          LinearGradient(
            colors: [
              NexusColor.electricBlue.opacity(
                colorScheme == .dark ? 0.18 : 0.10
              ),
              NexusColor.cyan.opacity(
                colorScheme == .dark ? 0.10 : 0.055
              ),
              Color.primary.opacity(0.025),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
          )
        )
        .overlay {
          RoundedRectangle(
            cornerRadius: ProfileAvatarPickerMetrics.cardRadius,
            style: .continuous
          )
          .stroke(Color.primary.opacity(0.10), lineWidth: 1)
        }

        if let avatar {
          Image(avatar.resourceName, bundle: .module)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(
              width: ProfileAvatarPickerMetrics.previewAvatarSize,
              height: ProfileAvatarPickerMetrics.previewAvatarSize
            )
            .clipShape(Circle())
            .shadow(
              color: NexusColor.electricBlue.opacity(0.24),
              radius: 18,
              y: 8
            )
            .id(avatar.id)
            .transition(
              reduceMotion
                ? .opacity
                : .scale(scale: 0.88).combined(with: .opacity)
            )
            .accessibilityHidden(true)
        } else {
          NexiView(
            mood: .greeting,
            size: 172,
            isInteractive: false
          )
          .allowsHitTesting(false)
          .accessibilityHidden(true)
          .transition(
            NexusMotion.presentationTransition(
              reduceMotion: reduceMotion
            )
          )
        }
      }
      .frame(
        maxWidth: .infinity,
        minHeight: ProfileAvatarPickerMetrics.previewHeight
      )

      Text(label)
        .font(.headline)
        .foregroundStyle(.primary)
        .contentTransition(reduceMotion ? .identity : .interpolate)
    }
    .animation(
      NexusMotion.resolved(.standard, reduceMotion: reduceMotion),
      value: selectedAvatarID
    )
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Предпросмотр аватара: \(label)")
    .accessibilityIdentifier("profile.avatar.preview")
  }

  private var suggestedAvatarSection: some View {
    VStack(alignment: .leading, spacing: 14) {
      VStack(alignment: .leading, spacing: 4) {
        Text(ProfileAvatarPickerCopy.collectionTitle)
          .font(.title3.weight(.bold))
          .accessibilityAddTraits(.isHeader)
        Text("Выберите готовый образ и подтвердите выбор")
          .font(.subheadline)
          .foregroundStyle(.secondary)
      }

      LazyVGrid(columns: gridColumns, spacing: 14) {
        ForEach(ProfileSuggestedAvatar.all) { avatar in
          suggestedAvatarButton(avatar)
        }
      }
    }
  }

  private func suggestedAvatarButton(
    _ avatar: ProfileSuggestedAvatar
  ) -> some View {
    let isSelected = avatar.id == selectedAvatarID
    return Button {
      withAnimation(
        NexusMotion.resolved(.quick, reduceMotion: reduceMotion)
      ) {
        selectedAvatarID = avatar.id
      }
    } label: {
      VStack(spacing: 7) {
        Image(avatar.resourceName, bundle: .module)
          .resizable()
          .scaledToFit()
          .frame(width: avatarSize, height: avatarSize)
          .clipShape(Circle())
          .overlay {
            Circle()
              .stroke(
                isSelected
                  ? NexusColor.electricBlue : Color.primary.opacity(0.12),
                lineWidth: isSelected ? 3 : 1
              )
          }
          .overlay(alignment: .bottomTrailing) {
            if isSelected {
              Image(systemName: "checkmark")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(NexusColor.electricBlue, in: Circle())
                .overlay(Circle().stroke(pickerBackground, lineWidth: 3))
                .transition(
                  NexusMotion.presentationTransition(
                    reduceMotion: reduceMotion
                  )
                )
            }
          }
          .accessibilityHidden(true)

        Text(avatar.title)
          .font(.caption.weight(.medium))
          .foregroundStyle(.primary)
          .multilineTextAlignment(.center)
          .lineLimit(2)
          .frame(maxWidth: .infinity, minHeight: 32, alignment: .top)
      }
      .padding(.horizontal, 6)
      .padding(.vertical, 10)
      .frame(maxWidth: .infinity)
      .background(
        Color.primary.opacity(
          isSelected ? (colorScheme == .dark ? 0.14 : 0.08) : 0.035
        ),
        in: RoundedRectangle(
          cornerRadius: ProfileAvatarPickerMetrics.cardRadius,
          style: .continuous
        )
      )
      .contentShape(
        RoundedRectangle(
          cornerRadius: ProfileAvatarPickerMetrics.cardRadius,
          style: .continuous
        )
      )
    }
    .buttonStyle(.plain)
    .disabled(store.isProfileMutationRunning)
    .accessibilityLabel("Аватар Nexi: \(avatar.title)")
    .accessibilityValue(isSelected ? "Выбрано" : "")
    .accessibilityAddTraits(isSelected ? .isSelected : [])
    .accessibilityIdentifier("profile.avatar.preset.\(avatar.id)")
  }

  private var confirmationBar: some View {
    VStack(spacing: 0) {
      Divider().overlay(NexusColor.separator)
      Button(action: uploadSelectedAvatar) {
        HStack(spacing: 10) {
          if store.isProfileMutationRunning {
            ProgressView().tint(.white)
          }
          Text(
            store.isProfileMutationRunning
              ? "Сохраняем…" : "Установить аватар"
          )
          .font(.body.weight(.semibold))
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
        .frame(minHeight: NexusControlMetric.regularHeight)
        .background(NexusColor.electricBlue, in: Capsule())
      }
      .buttonStyle(NexusLiquidPressStyle())
      .disabled(
        selectedAvatarID == nil || store.isProfileMutationRunning
      )
      .opacity(
        selectedAvatarID == nil || store.isProfileMutationRunning ? 0.48 : 1
      )
      .padding(.horizontal, 16)
      .padding(.vertical, 12)
      .accessibilityIdentifier("profile.avatar.confirm")
    }
    .background {
      if reduceTransparency {
        pickerBackground
      } else {
        Rectangle().fill(.ultraThinMaterial)
      }
    }
  }

  private func errorNotice(_ message: String) -> some View {
    Label {
      Text(message)
        .font(.footnote)
        .fixedSize(horizontal: false, vertical: true)
    } icon: {
      Image(systemName: "exclamationmark.triangle.fill")
    }
    .foregroundStyle(NexusColor.danger)
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(14)
    .background(
      NexusColor.danger.opacity(0.10),
      in: RoundedRectangle(cornerRadius: 16, style: .continuous)
    )
  }

  private var gridColumns: [GridItem] {
    [
      GridItem(
        .adaptive(
          minimum: dynamicTypeSize.isAccessibilitySize
            ? ProfileAvatarPickerMetrics.accessibilityMinimumCellWidth
            : ProfileAvatarPickerMetrics.regularMinimumCellWidth
        ),
        spacing: 12
      )
    ]
  }

  private var avatarSize: CGFloat {
    dynamicTypeSize.isAccessibilitySize
      ? ProfileAvatarPickerMetrics.accessibilityAvatarSize
      : ProfileAvatarPickerMetrics.regularAvatarSize
  }

  private var pickerBackground: Color {
    colorScheme == .dark
      ? NexusColor.ink
      : Color(red: 0.96, green: 0.97, blue: 0.99)
  }

  private var selectedAvatar: ProfileSuggestedAvatar? {
    guard let selectedAvatarID else { return nil }
    return ProfileSuggestedAvatar.all.first {
      $0.id == selectedAvatarID
    }
  }

  @MainActor
  private func uploadSelectedAvatar() {
    guard
      let selectedAvatarID,
      let avatar = ProfileSuggestedAvatar.all.first(where: {
        $0.id == selectedAvatarID
      })
    else { return }

    do {
      store.uploadAvatar(try avatar.makeUpload())
      Task { @MainActor in
        await store.waitForMutation()
        if store.errorMessage == nil { dismiss() }
      }
    } catch {
      present(error)
    }
  }

  #if canImport(PhotosUI)
    @MainActor
    private func importAvatar(_ item: PhotosPickerItem) async {
      defer { librarySelection = nil }
      do {
        guard let data = try await item.loadTransferable(type: Data.self) else {
          throw ProfileRemoteError.malformedResponse
        }
        let mediaType = avatarMediaType(item.supportedContentTypes)
        store.uploadAvatar(
          try AvatarUpload(
            data: data,
            fileName: "avatar.\(mediaType.preferredFileExtension)",
            mediaType: mediaType
          )
        )
        await store.waitForMutation()
        if store.errorMessage == nil { dismiss() }
      } catch {
        present(error)
      }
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

  @MainActor
  private func present(_ error: Error) {
    store.presentLocalError(
      (error as? LocalizedError)?.errorDescription
        ?? "Не удалось прочитать выбранное изображение"
    )
  }
}
