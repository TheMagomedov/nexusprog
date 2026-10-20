import NexusDesignSystem
import SwiftUI
#if canImport(PhotosUI)
import PhotosUI

/// The system picker owns the library and its thumbnails. Only explicitly
/// confirmed items cross into the file-backed attachment staging pipeline.
/// No broad Photos permission or asset enumeration is needed by the app.
struct ConversationAttachmentPicker: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .caption) private var categoryLabelSize = 11.0

    let capabilities: MessagingCapabilityPolicy
    let copy: (String, String) -> String
    let selectPhoto: (PhotosPickerItem) -> Void
    let chooseDocument: () -> Void
    let chooseVoice: () -> Void
    let chooseVideoNote: () -> Void
    let selectPhotos: (([PhotosPickerItem]) -> Void)?
    let maxSelectionCount: Int
    let chooseCamera: (() -> Void)?

    @State private var scope: ConversationAttachmentGalleryScope = .recents
    @State private var selection: [PhotosPickerItem] = []
    @State private var hasCompletedSelection = false

    init(capabilities: MessagingCapabilityPolicy,
         copy: @escaping (String, String) -> String,
         selectPhoto: @escaping (PhotosPickerItem) -> Void,
         chooseDocument: @escaping () -> Void,
         chooseVoice: @escaping () -> Void,
         chooseVideoNote: @escaping () -> Void,
         selectPhotos: (([PhotosPickerItem]) -> Void)? = nil,
         maxSelectionCount: Int = 10,
         chooseCamera: (() -> Void)? = nil) {
        self.capabilities = capabilities
        self.copy = copy
        self.selectPhoto = selectPhoto
        self.chooseDocument = chooseDocument
        self.chooseVoice = chooseVoice
        self.chooseVideoNote = chooseVideoNote
        self.selectPhotos = selectPhotos
        self.maxSelectionCount = selectPhotos == nil ? 1 : min(10, max(1, maxSelectionCount))
        self.chooseCamera = chooseCamera
    }

    private var scopes: [ConversationAttachmentGalleryScope] {
        ConversationAttachmentGalleryScope.available(in: capabilities)
    }

    private var effectiveScope: ConversationAttachmentGalleryScope? {
        scope.resolved(in: capabilities)
    }

    var body: some View {
        ZStack {
            NexusFormBackground().ignoresSafeArea()
            VStack(spacing: 0) {
                header
                if let effectiveScope {
                    gallery(scope: effectiveScope)
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "paperclip")
                            .font(.system(size: 34, weight: .medium))
                        Text(copy("Выберите тип вложения", "Choose an attachment"))
                            .font(.headline)
                            .multilineTextAlignment(.center)
                    }
                    .foregroundStyle(NexusColor.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(24)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 8) {
                if selectPhotos != nil, !selection.isEmpty { selectionConfirmation }
                categoryRail
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
        }
        .onChange(of: selection) { _, items in
            guard !hasCompletedSelection,
                  selectPhotos == nil,
                  effectiveScope != nil,
                  let item = items.first else { return }
            hasCompletedSelection = true
            selectPhoto(item)
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Button(action: dismiss.callAsFunction) {
                NexusLiquidOrb {
                    Image(systemName: "xmark")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(NexusColor.textPrimary)
                        .frame(width: 48, height: 48)
                        .contentShape(Circle())
                }
            }
            .buttonStyle(NexusLiquidPressStyle())
            .accessibilityLabel(copy("Закрыть", "Close"))
            .accessibilityIdentifier("attachment-picker-close")

            Spacer(minLength: 0)
            if scopes.count > 1 {
                Menu {
                    ForEach(scopes) { value in
                        Button {
                            scope = value
                        } label: {
                            if value == effectiveScope {
                                Label(scopeTitle(value), systemImage: "checkmark")
                            } else {
                                Text(scopeTitle(value))
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(scopeTitle(effectiveScope ?? .recents))
                            .font(.headline)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(NexusColor.textPrimary)
                    .padding(.horizontal, 8)
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("attachment-picker-gallery-filter")
                .accessibilityHint(copy("Выберите фото или видео", "Filter photos or videos"))
            } else {
                Text(effectiveScope.map(scopeTitle) ?? copy("Вложения", "Attachments"))
                    .font(.headline)
                    .foregroundStyle(NexusColor.textPrimary)
                    .frame(minHeight: 48)
            }
            Spacer(minLength: 0)
            Color.clear.frame(width: 48, height: 48)
                .accessibilityHidden(true)
                .allowsHitTesting(false)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func gallery(scope: ConversationAttachmentGalleryScope) -> some View {
        // Inline + continuous selection is supported by our iOS 17/macOS 14
        // baseline. The system controls grid density and accessible cell size.
        // Bound the UIKit picker's preferred height to the space remaining
        // below our header; it must not stretch a compact presentation.
        GeometryReader { geometry in
            PhotosPicker(
                "",
                selection: $selection,
                maxSelectionCount: maxSelectionCount,
                selectionBehavior: .continuousAndOrdered,
                matching: scope.filter,
                preferredItemEncoding: .current
            )
            .photosPickerStyle(.inline)
            .photosPickerAccessoryVisibility(.hidden, edges: .all)
            .id(scope)
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
            .disabled(hasCompletedSelection)
        }
    }

    private var categoryRail: some View {
        NexusLiquidCapsule {
            ScrollView(.horizontal) {
                HStack(spacing: 4) {
                    ForEach(availableActions) { action in
                        categoryButton(action)
                    }
                }
                .padding(5)
            }
            .scrollIndicators(.hidden)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func categoryButton(_ action: ComposerAttachmentAction) -> some View {
        Button {
            guard !hasCompletedSelection,
                  availableActions.contains(action)
            else { return }
            if action == .gallery {
                scope = .recents
            } else {
                hasCompletedSelection = true
                switch action {
                case .gallery: break
                case .camera: chooseCamera?()
                case .document: chooseDocument()
                case .voice: chooseVoice()
                case .videoNote: chooseVideoNote()
                }
            }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: categorySymbol(action))
                    .font(.system(size: 23, weight: .medium))
                    .frame(height: 27)
                Text(categoryTitle(action))
                    .font(.system(size: categoryLabelSize, weight: .medium))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundStyle(action == .gallery
                ? NexusColor.electricBlue : NexusColor.textPrimary)
            .padding(.horizontal, dynamicTypeSize.isAccessibilitySize ? 15 : 10)
            .padding(.vertical, 8)
            .frame(minWidth: 66, minHeight: 60)
            .background {
                if action == .gallery {
                    Capsule().fill(NexusColor.electricBlue.opacity(0.11))
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(NexusLiquidPressStyle())
        .accessibilityLabel(categoryTitle(action))
        .accessibilityIdentifier(categoryIdentifier(action))
        .accessibilityAddTraits(action == .gallery ? [.isSelected] : [])
        .accessibilityHint(action == .gallery
            ? copy("Выберите файлы для предпросмотра", "Choose items to preview")
            : "")
    }

    private func scopeTitle(_ value: ConversationAttachmentGalleryScope) -> String {
        switch value {
        case .recents: copy("Недавние", "Recents")
        case .photos: copy("Фото", "Photos")
        case .videos: copy("Видео", "Videos")
        }
    }

    private func categoryTitle(_ action: ComposerAttachmentAction) -> String {
        switch action {
        case .gallery: copy("Галерея", "Gallery")
        case .camera: copy("Камера", "Camera")
        case .document: copy("Файл", "File")
        case .voice: copy("Голос", "Voice")
        case .videoNote: copy("Кружок", "Video note")
        }
    }

    private func categorySymbol(_ action: ComposerAttachmentAction) -> String {
        switch action {
        case .gallery: "photo.on.rectangle.angled"
        case .camera: "camera"
        case .document: "doc"
        case .voice: "waveform"
        case .videoNote: "video"
        }
    }

    private func categoryIdentifier(_ action: ComposerAttachmentAction) -> String {
        switch action {
        case .gallery: "attachment-picker-photos"
        case .camera: "attachment-picker-camera"
        case .document: "attachment-picker-document"
        case .voice: "attachment-picker-voice"
        case .videoNote: "attachment-picker-video-note"
        }
    }

    private var availableActions: [ComposerAttachmentAction] {
        ComposerAttachmentAction.available(in: capabilities).filter { action in
            action != .camera || (chooseCamera != nil && ConversationCameraAvailability.isAvailable)
        }
    }

    private var selectionConfirmation: some View {
        Button {
            guard !hasCompletedSelection, effectiveScope != nil,
                  !selection.isEmpty, let selectPhotos else { return }
            hasCompletedSelection = true
            selectPhotos(Array(selection.prefix(maxSelectionCount)))
        } label: {
            Text(copy("Добавить: \(selection.count)", "Add \(selection.count)"))
                .font(.body.weight(.semibold)).foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(NexusColor.electricBlue, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(NexusLiquidPressStyle()).disabled(hasCompletedSelection)
        .accessibilityIdentifier("attachment-picker-confirm-selection")
        .accessibilityHint(copy("Порядок соответствует номерам на фото", "Items keep their numbered selection order"))
    }
}

private extension ConversationAttachmentGalleryScope {
    var filter: PHPickerFilter {
        switch self {
        case .recents: .any(of: [.images, .videos])
        case .photos: .images
        case .videos: .videos
        }
    }
}
#endif

/// A gallery filter may never broaden the chat's transport capability. In
/// particular, returning to Recents in a video-only chat must not offer photos.
enum ConversationAttachmentGalleryScope: String, CaseIterable, Identifiable {
    case recents
    case photos
    case videos

    var id: String { rawValue }

    static func available(in policy: MessagingCapabilityPolicy) -> [Self] {
        switch (policy.allows(.photo), policy.allows(.video)) {
        case (true, true): [.recents, .photos, .videos]
        case (true, false): [.photos]
        case (false, true): [.videos]
        case (false, false): []
        }
    }

    func resolved(in policy: MessagingCapabilityPolicy) -> Self? {
        let scopes = Self.available(in: policy)
        return scopes.contains(self) ? self : scopes.first
    }
}
