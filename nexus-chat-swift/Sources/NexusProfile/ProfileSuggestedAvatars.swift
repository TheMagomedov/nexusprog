import Foundation
import NexusDesignSystem
import Observation
import SwiftUI

#if canImport(PhotosUI)
  import PhotosUI
  import UniformTypeIdentifiers
#endif

enum ProfileAvatarPickerMetrics {
  static let cardRadius: CGFloat = 22
  static let previewHeight: CGFloat = 204
  static let previewAvatarSize: CGFloat = 148
}

enum ProfileAvatarPickerCopy {
  static let previewTitle = "Ваше фото"
  static let previewSubtitle = "Выберите изображение из медиатеки устройства"
}

struct ProfileAvatarPickerView: View {
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.dismiss) private var dismiss

  @Bindable private var store: ProfileStore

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
          #else
            unavailableNotice
          #endif
        }
        .frame(maxWidth: 680)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .padding(.top, 18)
        .padding(.bottom, 32)
      }
      .background(pickerBackground.ignoresSafeArea())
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

  private var avatarPreviewStage: some View {
    VStack(spacing: 10) {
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

        ZStack(alignment: .bottomTrailing) {
          Circle()
            .fill(
              LinearGradient(
                colors: [
                  NexusColor.electricBlue.opacity(0.92),
                  NexusColor.cyan.opacity(0.72),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
              )
            )
            .overlay {
              Circle().stroke(Color.white.opacity(0.26), lineWidth: 1)
            }

          Image(systemName: "person.crop.circle.fill")
            .font(.system(size: 82, weight: .regular))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(Color.white.opacity(0.94))

          Image(systemName: "photo.badge.plus")
            .font(.system(size: 17, weight: .bold))
            .foregroundStyle(NexusColor.electricBlue)
            .frame(width: 38, height: 38)
            .background(.white, in: Circle())
            .overlay {
              Circle().stroke(Color.primary.opacity(0.08), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.16), radius: 8, y: 4)
            .offset(x: -2, y: -2)
        }
        .frame(
          width: ProfileAvatarPickerMetrics.previewAvatarSize,
          height: ProfileAvatarPickerMetrics.previewAvatarSize
        )
        .shadow(
          color: NexusColor.electricBlue.opacity(0.22),
          radius: 18,
          y: 8
        )
        .accessibilityHidden(true)

        if store.isProfileMutationRunning {
          ProgressView()
            .controlSize(.large)
            .tint(.white)
            .padding(18)
            .background(.ultraThinMaterial, in: Circle())
            .accessibilityLabel("Сохраняем фото")
        }
      }
      .frame(
        maxWidth: .infinity,
        minHeight: ProfileAvatarPickerMetrics.previewHeight
      )

      Text(ProfileAvatarPickerCopy.previewTitle)
        .font(.headline)
        .foregroundStyle(.primary)

      Text(ProfileAvatarPickerCopy.previewSubtitle)
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
    }
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("profile.avatar.preview")
  }

  #if canImport(PhotosUI)
    private var libraryPicker: some View {
      let cardFillOpacity = colorScheme == .dark ? 0.08 : 0.045
      let isSaving = store.isProfileMutationRunning
      return PhotosPicker(selection: $librarySelection, matching: .images) {
        HStack(spacing: 14) {
          Image(systemName: "photo.on.rectangle.angled")
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 42, height: 42)
            .background(NexusColor.electricBlue, in: Circle())
            .accessibilityHidden(true)

          VStack(alignment: .leading, spacing: 2) {
            Text(
              isSaving ? "Сохраняем фото…" : "Выбрать фото"
            )
            .font(.body.weight(.semibold))
            .foregroundStyle(.primary)
            Text("Из медиатеки устройства")
              .font(.subheadline)
              .foregroundStyle(.secondary)
          }

          Spacer(minLength: 8)

          if isSaving {
            ProgressView()
          } else {
            Image(systemName: "chevron.right")
              .font(.footnote.weight(.semibold))
              .foregroundStyle(.tertiary)
              .accessibilityHidden(true)
          }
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
      .disabled(isSaving)
      .onChange(of: librarySelection) { _, item in
        guard let item else { return }
        Task { await importAvatar(item) }
      }
      .accessibilityIdentifier("profile.avatar.library")
    }
  #else
    private var unavailableNotice: some View {
      Label(
        "Выбор фото доступен на поддерживаемом устройстве",
        systemImage: "photo"
      )
      .font(.subheadline)
      .foregroundStyle(.secondary)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(16)
      .background(
        Color.primary.opacity(0.04),
        in: RoundedRectangle(
          cornerRadius: ProfileAvatarPickerMetrics.cardRadius,
          style: .continuous
        )
      )
    }
  #endif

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

  private var pickerBackground: Color {
    colorScheme == .dark
      ? NexusColor.ink
      : Color(red: 0.96, green: 0.97, blue: 0.99)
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
