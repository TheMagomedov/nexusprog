import Foundation
import NexusDesignSystem
import NexusDomain
import SwiftUI
#if canImport(QuickLook) && canImport(UIKit)
import QuickLook
import UIKit
#endif

struct AttachmentPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .subheadline) private var actionTitleSize = 15.0
    @ScaledMetric(relativeTo: .caption) private var actionSubtitleSize = 12.0
    let capabilities: MessagingCapabilityPolicy
    let copy: (String, String) -> String
    let choosePhoto: () -> Void
    let chooseDocument: () -> Void
    let chooseVoice: () -> Void
    let chooseVideoNote: () -> Void

    var body: some View {
        ZStack {
            sheetBackground.ignoresSafeArea()

            VStack(spacing: 14) {
                attachmentHeader
                    .nexusStaggeredEntrance(index: 0, offset: 7)

                ScrollView {
                    VStack(spacing: 14) {
                        LazyVGrid(
                            columns: dynamicTypeSize.isAccessibilitySize
                                ? [GridItem(.flexible())]
                                : [GridItem(.flexible(), spacing: 10),
                                   GridItem(.flexible(), spacing: 10)],
                            spacing: 10
                        ) {
        #if canImport(PhotosUI)
                            if capabilities.allows(.photo)
                                || capabilities.allows(.video)
                            {
                                attachmentAction(
                                    title: copy("Фото и видео", "Photos & videos"),
                                    subtitle: copy("Медиатека", "Photo library"),
                                    systemName: "photo.on.rectangle.angled",
                                    identifier: "attachment-picker-photos",
                                    action: choosePhoto
                                )
                                .accessibilityHint(copy(
                                    "Открывает системный выбор без доступа ко всей медиатеке",
                                    "Opens the system picker without reading the whole library"
                                ))
                            }
        #endif
                            if capabilities.allows(.document) {
                                attachmentAction(
                                    title: copy("Файл", "File"),
                                    subtitle: copy("Документ", "Document"),
                                    systemName: "doc.fill",
                                    identifier: "attachment-picker-document",
                                    action: chooseDocument
                                )
                            }
                            if capabilities.allows(.voice) {
                                attachmentAction(
                                    title: copy("Голос", "Voice"),
                                    subtitle: copy("Записать", "Record"),
                                    systemName: "waveform",
                                    identifier: "attachment-picker-voice",
                                    action: chooseVoice
                                )
                            }
                            if capabilities.allows(.videoNote) {
                                attachmentAction(
                                    title: copy("Кружок", "Video note"),
                                    subtitle: copy("Камера", "Camera"),
                                    systemName: "video.fill",
                                    identifier: "attachment-picker-video-note",
                                    action: chooseVideoNote
                                )
                            }
                        }
                        .nexusStaggeredEntrance(index: 1, offset: 9)
                        .padding(.horizontal, 18)

                        Label(
                            copy(
                                "Вы отправляете только выбранный файл",
                                "Only the file you choose is shared"
                            ),
                            systemImage: "lock.shield"
                        )
                        .font(.caption.weight(.medium))
                        .foregroundStyle(NexusColor.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 22)
                        .nexusStaggeredEntrance(index: 2, offset: 7)

                    }
                    .padding(.bottom, 8)
                }
            }
            .padding(.top, 4)
            .padding(.bottom, 12)
        }
    }

    @ViewBuilder
    private var sheetBackground: some View {
        if reduceTransparency {
            colorScheme == .dark
                ? Color(red: 0.08, green: 0.09, blue: 0.10)
                : Color(red: 0.97, green: 0.97, blue: 0.98)
        } else {
            Color.clear
        }
    }

    private var attachmentHeader: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(copy("Вложения", "Attachments"))
                    .font(.title3.bold())
                Text(copy(
                    "Что отправить в чат?",
                    "What would you like to send?"
                ))
                .font(.subheadline)
                .foregroundStyle(NexusColor.textSecondary)
            }

            Spacer(minLength: 0)

            Button(action: dismiss.callAsFunction) {
                NexusLiquidOrb {
                    Image(systemName: "xmark")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(NexusColor.textPrimary)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
            }
            .buttonStyle(NexusLiquidPressStyle())
            .accessibilityLabel(copy("Закрыть", "Close"))
            .accessibilityIdentifier("attachment-picker-close")
            .fixedSize()
        }
        .padding(.horizontal, 18)
        .frame(minHeight: NexusConversationMetric.attachmentHeaderHeight)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func attachmentAction(
        title: String,
        subtitle: String,
        systemName: String,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            NexusLiquidPanel(cornerRadius: 24) {
                HStack(spacing: 12) {
                    Image(systemName: systemName)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(NexusColor.textPrimary)
                        .frame(width: 44, height: 44)
                        .background(
                            Color.primary.opacity(0.09),
                            in: RoundedRectangle(
                                cornerRadius: 15,
                                style: .continuous
                            )
                        )

                    VStack(alignment: .leading, spacing: 3) {
                        Text(title)
                            .font(.system(size: actionTitleSize, weight: .semibold))
                            .foregroundStyle(NexusColor.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(subtitle)
                            .font(.system(size: actionSubtitleSize, weight: .medium))
                            .foregroundStyle(NexusColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .frame(minHeight: NexusConversationMetric.attachmentActionHeight)
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(NexusLiquidPressStyle())
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(subtitle)")
        .accessibilityIdentifier(identifier)
    }
}

struct PendingAttachmentRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let attachment: PendingFileAttachment
    let isPreparing: Bool
    let inspect: () -> Void
    let remove: () -> Void
    let copy: (String, String) -> String

    @State private var thumbnail: RenderedThumbnail?

    private struct RenderedThumbnail {
        let attachmentID: UUID
        let image: CGImage
    }

    var body: some View {
        HStack(spacing: 8) {
            Button(action: inspect) {
                HStack(spacing: 10) {
                    attachmentThumbnail
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(NexusColor.textPrimary)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                            .truncationMode(.middle)
                        Text(details)
                            .font(.caption)
                            .foregroundStyle(NexusColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(isPreparing
                            ? copy("Подготовка к отправке…", "Preparing to send…")
                            : copy("Посмотреть перед отправкой", "Preview before sending"))
                            .font(.caption)
                            .foregroundStyle(NexusColor.electricBlue)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 56)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isPreparing)
            .accessibilityLabel("\(title), \(details)")
            .accessibilityHint(copy("Открыть предпросмотр вложения", "Open attachment preview"))
            .accessibilityIdentifier("pending-attachment-preview")

            Button(action: remove) {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(NexusColor.textSecondary)
                    .frame(width: NexusControlMetric.minimumTouch,
                           height: NexusControlMetric.minimumTouch)
                    .contentShape(Rectangle())
            }
            .buttonStyle(NexusLiquidPressStyle())
            .accessibilityLabel(copy("Убрать вложение", "Remove attachment"))
            .accessibilityIdentifier("pending-attachment-remove")
        }
        .padding(8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: NexusRadius.compact))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pending-attachment-row")
        .task(id: attachment.id) { await loadThumbnail() }
    }

    private var attachmentThumbnail: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10)
                .fill(NexusColor.electricBlue.opacity(0.12))
            if let thumbnail, thumbnail.attachmentID == attachment.id {
                Image(decorative: thumbnail.image, scale: 1)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: icon)
                    .font(.title2)
                    .foregroundStyle(NexusColor.electricBlue)
            }
            if attachment.kind == .video || attachment.kind == .videoNote {
                Image(systemName: "play.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(Color.black.opacity(0.5), in: Circle())
            }
        }
        .frame(width: 56, height: 56)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .accessibilityHidden(true)
    }

    private var title: String {
        switch attachment.kind {
        case .photo: copy("Фото", "Photo")
        case .video: copy("Видео", "Video")
        case .videoNote: copy("Видеокружок", "Video note")
        case .voice: copy("Голосовое сообщение", "Voice message")
        case .document: attachment.fileName
        }
    }

    private var details: String {
        var values = [ByteCountFormatter.string(fromByteCount: attachment.byteCount, countStyle: .file)]
        if let duration = attachment.durationSeconds, duration > 0 {
            values.append(String(format: "%d:%02d", duration / 60, duration % 60))
        }
        if let width = attachment.width, let height = attachment.height,
           width > 0, height > 0 {
            values.append("\(width) × \(height)")
        }
        return values.joined(separator: " · ")
    }

    private var icon: String {
        switch attachment.kind {
        case .photo: "photo.fill"
        case .video, .videoNote: "video.fill"
        case .document: "doc.fill"
        case .voice: "waveform"
        }
    }

    private func loadThumbnail() async {
        let id = attachment.id
        let url = attachment.fileURL
        let kind = attachment.kind
        let operation = Task.detached(priority: .userInitiated) { () -> CGImage? in
            do {
                switch kind {
                case .photo: return try SelectedAttachmentPreview.photoThumbnail(at: url)
                case .video, .videoNote:
                    return try await SelectedAttachmentPreview.videoThumbnail(at: url)
                case .voice, .document: return nil
                }
            } catch { return nil }
        }
        let image = await withTaskCancellationHandler {
            await operation.value
        } onCancel: {
            operation.cancel()
        }
        guard !Task.isCancelled else { return }
        thumbnail = image.map { RenderedThumbnail(attachmentID: id, image: $0) }
    }
}

struct SelectedAttachmentInspectionSheet: View {
    @Environment(\.dismiss) private var dismiss
    let attachment: PendingFileAttachment
    let copy: (String, String) -> String
    @State private var inspectedURL: URL?
    @State private var isUnavailable = false

    var body: some View {
        NavigationStack {
            Group {
                if let inspectedURL {
                    LocalAttachmentFilePreview(url: inspectedURL, title: attachment.fileName)
                        .accessibilityIdentifier("selected-attachment-preview-content")
                } else if isUnavailable {
                    ContentUnavailableView(
                        copy("Предпросмотр недоступен", "Preview unavailable"),
                        systemImage: "doc.questionmark",
                        description: Text(copy(
                            "Файл недоступен или его формат не поддерживается. Выберите его ещё раз.",
                            "The file is unavailable or its format is unsupported. Select it again."
                        ))
                    )
                } else {
                    ProgressView().accessibilityLabel(copy("Открываем вложение", "Opening attachment"))
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                inspectionHeader
            }
#if os(iOS)
            .toolbar(.hidden, for: .navigationBar)
#endif
        }
        .accessibilityIdentifier("selected-attachment-preview-sheet")
        .task(id: attachment.id) {
            do {
                let url = try SelectedAttachmentPreview.validatedURL(attachment.fileURL)
#if canImport(QuickLook) && canImport(UIKit)
                guard QLPreviewController.canPreview(url as NSURL) else {
                    isUnavailable = true
                    return
                }
#endif
                guard !Task.isCancelled else { return }
                inspectedURL = url
            } catch { isUnavailable = true }
        }
    }

    /// A toolbar confirmation item can replace its label with a 36pt system
    /// button. Keep this control in our layout so the whole 44pt label is hit
    /// tested, including with larger text and a long document name.
    private var inspectionHeader: some View {
        HStack(spacing: 12) {
            Text(attachment.fileName)
                .font(.headline)
                .foregroundStyle(NexusColor.textPrimary)
                .lineLimit(2)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: dismiss.callAsFunction) {
                Text(copy("Готово", "Done"))
                    .font(.body.weight(.semibold))
                    .foregroundStyle(NexusColor.electricBlue)
                    .padding(.horizontal, 8)
                    .frame(minWidth: NexusControlMetric.minimumTouch,
                           minHeight: NexusControlMetric.minimumTouch)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityIdentifier("selected-attachment-preview-close")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .background(.regularMaterial)
    }
}

/// Shared system inspection for the existing received-document viewer and the
/// selected local attachment. Neither caller hands off file ownership here.
#if canImport(QuickLook) && canImport(UIKit)
struct LocalAttachmentFilePreview: UIViewControllerRepresentable {
    let url: URL
    let title: String

    func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        controller.navigationItem.title = title
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {
        guard context.coordinator.url != url else { return }
        context.coordinator.url = url
        controller.reloadData()
    }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        var url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }
}
#else
struct LocalAttachmentFilePreview: View {
    let url: URL
    let title: String
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "doc.fill").font(.largeTitle)
            Text(title).font(.headline)
            Text(url.lastPathComponent).font(.caption)
        }
    }
}
#endif
