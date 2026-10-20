import NexusDesignSystem
import SwiftUI
#if os(iOS)
import UIKit

enum ConversationVideoEditQuality: String, CaseIterable, Identifiable {
    case high, balanced, compact
    var id: String { rawValue }

    func title(_ copy: (String, String) -> String) -> String {
        switch self {
        case .high: copy("Высокое качество", "High quality")
        case .balanced: copy("Среднее качество", "Medium quality")
        case .compact: copy("Компактный файл", "Smaller file")
        }
    }

    var nativeQuality: UIImagePickerController.QualityType {
        switch self {
        case .high: .typeHigh
        case .balanced: .typeMedium
        case .compact: .typeLow
        }
    }
}

/// UIVideoEditorController owns trimming/export UI; we stage its output as a
/// new file before dismissing it. Cancelling leaves the source untouched.
struct ConversationVideoEditSheet: View {
    let url: URL
    let quality: ConversationVideoEditQuality
    let copy: (String, String) -> String
    let onComplete: (PendingFileAttachment?) -> Void
    @State private var preparation = AttachmentEditPreparation()
    @State private var editorError = false

    var body: some View {
        NativeConversationVideoEditor(url: url, quality: quality,
            saved: { output in
                preparation.prepare(from: output, kind: .video) { onComplete($0) }
            }, cancelled: { onComplete(nil) }, failed: { editorError = true })
            .ignoresSafeArea()
            .overlay {
                if preparation.isPreparing {
                    ZStack {
                        Color.black.opacity(0.25).ignoresSafeArea()
                        ProgressView(copy("Сохраняем видео…", "Saving video…"))
                            .padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
                    }
                }
            }
            .interactiveDismissDisabled(preparation.isPreparing)
            .onDisappear { preparation.cancel() }
            .alert(copy("Не удалось сохранить видео", "Unable to save video"),
                   isPresented: Binding(get: { editorError || preparation.error != nil },
                                        set: { if !$0 { editorError = false } })) {
                Button(copy("Закрыть", "Close")) { onComplete(nil) }
            } message: {
                Text(copy("Исходное видео сохранено. Попробуйте ещё раз.", "Your original video is safe. Try again."))
            }
    }
}

private struct NativeConversationVideoEditor: UIViewControllerRepresentable {
    let url: URL
    let quality: ConversationVideoEditQuality
    let saved: (URL) -> Void
    let cancelled: () -> Void
    let failed: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }
    func makeUIViewController(context: Context) -> UIVideoEditorController {
        let controller = UIVideoEditorController()
        controller.videoPath = url.path
        controller.videoQuality = quality.nativeQuality
        controller.delegate = context.coordinator
        return controller
    }
    func updateUIViewController(_ controller: UIVideoEditorController, context: Context) {
        context.coordinator.parent = self
    }
    static func dismantleUIViewController(_ controller: UIVideoEditorController, coordinator: Coordinator) {
        coordinator.isActive = false
        controller.delegate = nil
    }
    @MainActor final class Coordinator: NSObject, UIVideoEditorControllerDelegate, UINavigationControllerDelegate {
        var parent: NativeConversationVideoEditor
        var isActive = true
        private var didFinish = false
        init(parent: NativeConversationVideoEditor) { self.parent = parent }
        func videoEditorController(_ editor: UIVideoEditorController, didSaveEditedVideoToPath editedVideoPath: String) {
            guard isActive, !didFinish else { return }
            didFinish = true
            parent.saved(URL(fileURLWithPath: editedVideoPath))
        }
        func videoEditorControllerDidCancel(_ editor: UIVideoEditorController) {
            guard isActive, !didFinish else { return }
            didFinish = true
            parent.cancelled()
        }
        func videoEditorController(_ editor: UIVideoEditorController, didFailWithError error: any Error) {
            guard isActive, !didFinish else { return }
            didFinish = true
            parent.failed()
        }
    }
}
#endif
