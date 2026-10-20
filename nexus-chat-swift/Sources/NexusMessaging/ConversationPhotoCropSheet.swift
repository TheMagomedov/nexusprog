import NexusDesignSystem
import SwiftUI

struct ConversationPhotoCropSheet: View {
    @Environment(\.composerMediaPreviewAccess) private var previewAccess
    let url: URL
    let copy: (String, String) -> String
    let onComplete: (PendingFileAttachment?) -> Void
    @State private var image: CGImage?
    @State private var failed = false
    @State private var aspect: CGFloat = 1
    @State private var zoom: CGFloat = 1
    @GestureState private var liveZoom: CGFloat = 1
    @State private var translation: CGSize = .zero
    @GestureState private var liveTranslation: CGSize = .zero
    @State private var highQuality = true
    @State private var preparation = AttachmentEditPreparation()

    var body: some View {
        VStack(spacing: 16) {
            header
            if let image {
                GeometryReader { geometry in
                    let width = max(1, min(geometry.size.width, max(1, geometry.size.height - 64) * aspect))
                    let viewport = CGSize(width: width, height: width / aspect)
                    cropCanvas(image, viewport: viewport)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .padding(.horizontal, 16)
                controls
            } else if failed {
                ContentUnavailableView(copy("Это фото нельзя обрезать", "This photo cannot be cropped"),
                                       systemImage: "crop", description: Text(copy("Исходный файл не изменён.", "Your original file is unchanged.")))
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if preparation.error != nil {
                NexusStatusNotice(message: copy("Не удалось сохранить фото. Попробуйте ещё раз.", "Could not save the photo. Try again."),
                                  tone: .critical, accessibilityIdentifier: "attachment-crop-error").padding(.horizontal, 16)
            }
        }
        .background(NexusFormBackground())
        .interactiveDismissDisabled(preparation.isPreparing)
        .onDisappear { preparation.cancel() }
        .task(id: url) {
            image = nil
            failed = false
            let access = previewAccess
            let operation = Task.detached(priority: .userInitiated) { try AttachmentPhotoCrop.preview(at: url, access: access) }
            do {
                let loaded = try await withTaskCancellationHandler { try await operation.value }
                    onCancel: { operation.cancel() }
                guard !Task.isCancelled else { return }
                image = loaded
                aspect = CGFloat(loaded.width) / CGFloat(loaded.height)
            } catch { if !Task.isCancelled { failed = true } }
        }
        .accessibilityIdentifier("attachment-photo-crop")
    }

    private var header: some View {
        HStack {
            Text(copy("Обрезать фото", "Crop photo")).font(.headline).frame(maxWidth: .infinity, alignment: .leading)
            Button { onComplete(nil) } label: {
                Image(systemName: "xmark").font(.system(size: 18)).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(copy("Отмена", "Cancel"))
            .accessibilityIdentifier("attachment-crop-cancel")
            .disabled(preparation.isPreparing)
        }.padding(.horizontal, 16).padding(.top, 8)
    }

    private func cropCanvas(_ image: CGImage, viewport: CGSize) -> some View {
        let size = CGSize(width: image.width, height: image.height)
        let scale = min(4, max(1, zoom * liveZoom))
        let offset = AttachmentPhotoCropGeometry.boundedTranslation(image: size, viewport: viewport, zoom: scale,
            translation: CGSize(width: translation.width + liveTranslation.width, height: translation.height + liveTranslation.height))
        let rect = AttachmentPhotoCropGeometry.normalizedRect(image: size, viewport: viewport, zoom: scale, translation: offset)
        return VStack(spacing: 12) {
            Image(decorative: image, scale: 1)
                .resizable().scaledToFill().frame(width: viewport.width, height: viewport.height)
                .scaleEffect(scale).offset(offset)
                .frame(width: viewport.width, height: viewport.height).clipped()
                .overlay { Rectangle().stroke(.white.opacity(0.9), lineWidth: 1) }
                .contentShape(Rectangle())
                .gesture(DragGesture().updating($liveTranslation) { value, state, _ in state = value.translation }
                    .onEnded { value in translation = AttachmentPhotoCropGeometry.boundedTranslation(image: size, viewport: viewport, zoom: zoom,
                        translation: CGSize(width: translation.width + value.translation.width, height: translation.height + value.translation.height)) })
                .simultaneousGesture(MagnifyGesture().updating($liveZoom) { value, state, _ in state = value.magnification }
                    .onEnded { value in zoom = min(4, max(1, zoom * value.magnification))
                        translation = AttachmentPhotoCropGeometry.boundedTranslation(image: size, viewport: viewport, zoom: zoom, translation: translation) })
                .accessibilityLabel(copy("Область обрезки", "Crop area"))
                .accessibilityHint(copy("Перемещайте и увеличивайте фото", "Move and zoom the photo"))
                .accessibilityValue("\(Int(scale * 100))%")
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: zoom = min(4, zoom + 0.25)
                    case .decrement: zoom = max(1, zoom - 0.25)
                    @unknown default: break
                    }
                    translation = AttachmentPhotoCropGeometry.boundedTranslation(image: size, viewport: viewport, zoom: zoom, translation: translation)
                }
            Button {
                guard let rect, !preparation.isPreparing else { return }
                let url = url
                let highQuality = highQuality
                let access = previewAccess
                preparation.prepare(operation: {
                    let operation = Task.detached(priority: .userInitiated) { try AttachmentPhotoCrop.stage(from: url, rect: rect, highQuality: highQuality, access: access) }
                    return try await withTaskCancellationHandler { try await operation.value } onCancel: { operation.cancel() }
                }) { onComplete($0) }
            } label: {
                HStack {
                    if preparation.isPreparing { ProgressView().tint(.white) }
                    Text(copy("Использовать фото", "Use photo")).font(.body.weight(.semibold))
                }.foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 48)
                    .background(NexusColor.electricBlue, in: Capsule()).contentShape(Capsule())
            }
            .disabled(preparation.isPreparing).accessibilityIdentifier("attachment-crop-save")
        }
        .disabled(preparation.isPreparing)
    }

    private var controls: some View {
        HStack {
            Menu {
                Button(copy("Исходные пропорции", "Original proportions")) { if let image { setAspect(CGFloat(image.width) / CGFloat(image.height)) } }
                Button("1:1") { setAspect(1) }
                Button("4:3") { setAspect(4 / 3) }
                Button("16:9") { setAspect(16 / 9) }
            } label: {
                Label(copy("Пропорции", "Ratio"), systemImage: "aspectratio").frame(minHeight: 44)
            }
            Spacer()
            Menu {
                Picker(copy("Качество фото", "Photo quality"), selection: $highQuality) {
                    Text(copy("Высокое", "High")).tag(true)
                    Text(copy("Стандартное", "Standard")).tag(false)
                }
            } label: {
                Text(highQuality ? copy("Высокое качество", "High quality") : copy("Стандартное", "Standard")).frame(minHeight: 44)
            }
        }.font(.subheadline).padding(.horizontal, 20).padding(.bottom, 8).disabled(preparation.isPreparing)
    }

    private func setAspect(_ value: CGFloat) { aspect = value; zoom = 1; translation = .zero }
}
