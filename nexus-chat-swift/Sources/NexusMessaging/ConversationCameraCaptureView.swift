import AVFoundation
import ImageIO
import NexusDesignSystem
import SwiftUI
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#endif

@MainActor
enum ConversationCameraAvailability {
    static var isAvailable: Bool {
#if os(iOS)
        UIImagePickerController.isSourceTypeAvailable(.camera)
#else
        false
#endif
    }
}

#if os(iOS)
/// System camera, scoped to the chat's verified media capabilities. A result
/// transfers ownership only after it has been copied into protected staging.
struct ConversationCameraCaptureView: View {
    let capabilities: MessagingCapabilityPolicy
    let copy: (String, String) -> String
    let onComplete: (PendingFileAttachment?) -> Void
    @State private var authorization: Bool?
    @State private var isPreparing = false
    @State private var errorMessage: String?

    var body: some View {
        ZStack {
            NexusFormBackground().ignoresSafeArea()
            if authorization == true, ConversationCameraAvailability.isAvailable {
                NativeConversationCamera(capabilities: capabilities, onComplete: onComplete,
                    onPreparing: { isPreparing = $0 },
                    onError: { _ in errorMessage = copy("Не удалось подготовить съёмку. Попробуйте ещё раз.", "Could not prepare your capture. Try again.") })
                    .ignoresSafeArea()
            } else if authorization == false {
                ContentUnavailableView {
                    Label(copy("Камера недоступна", "Camera unavailable"), systemImage: "camera")
                } description: {
                    Text(copy("Разрешите доступ к камере в настройках, чтобы сделать фото или видео.",
                              "Allow camera access in Settings to take a photo or video."))
                } actions: {
                    Button(copy("Закрыть", "Close")) { onComplete(nil) }.frame(minHeight: 44)
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        Link(copy("Открыть настройки", "Open Settings"), destination: url).frame(minHeight: 44)
                    }
                }
            } else {
                ProgressView().accessibilityLabel(copy("Открываем камеру", "Opening camera"))
            }
            if isPreparing {
                Color.black.opacity(0.25).ignoresSafeArea()
                ProgressView(copy("Подготовка…", "Preparing…"))
                    .padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
            }
        }
        .interactiveDismissDisabled(isPreparing)
        .alert(copy("Не удалось подготовить файл", "Unable to prepare file"),
               isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button(copy("Готово", "OK")) { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
        .task {
            guard ConversationCameraAvailability.isAvailable,
                  capabilities.allows(.photo) || capabilities.allows(.video) else {
                authorization = false
                return
            }
            let allowed: Bool
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: allowed = true
            case .notDetermined: allowed = await AVCaptureDevice.requestAccess(for: .video)
            default: allowed = false
            }
            guard !Task.isCancelled else { return }
            authorization = allowed
        }
    }
}

private struct NativeConversationCamera: UIViewControllerRepresentable {
    let capabilities: MessagingCapabilityPolicy
    let onComplete: (PendingFileAttachment?) -> Void
    let onPreparing: (Bool) -> Void
    let onError: (any Error) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.mediaTypes = supportedTypes
        picker.cameraCaptureMode = capabilities.allows(.photo) ? .photo : .video
        // The system supplies its crop/trim editor; the original is never
        // changed in our draft storage while the user is editing.
        picker.allowsEditing = true
        picker.videoQuality = .typeHigh
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {
        context.coordinator.parent = self
    }

    static func dismantleUIViewController(_ controller: UIImagePickerController, coordinator: Coordinator) {
        coordinator.cancel()
        controller.delegate = nil
    }

    private var supportedTypes: [String] {
        let available = Set(UIImagePickerController.availableMediaTypes(for: .camera) ?? [])
        return [(MessagingCapability.photo, UTType.image.identifier), (.video, UTType.movie.identifier)]
            .filter { capabilities.allows($0.0) && available.contains($0.1) }.map(\.1)
    }

    @MainActor
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        var parent: NativeConversationCamera
        private var stagingTask: Task<Void, Never>?
        private var isActive = true
        private var didComplete = false

        init(parent: NativeConversationCamera) { self.parent = parent }

        func cancel() {
            isActive = false
            stagingTask?.cancel()
            stagingTask = nil
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            guard isActive, !didComplete else { return }
            didComplete = true
            parent.onComplete(nil)
        }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            guard isActive, !didComplete, stagingTask == nil else { return }
            let operation: Task<PendingFileAttachment, Error>
            if let type = info[.mediaType] as? String, UTType(type)?.conforms(to: .movie) == true,
               parent.capabilities.allows(.video), let url = info[.mediaURL] as? URL {
                operation = Task.detached(priority: .userInitiated) {
                    try Task.checkCancellation()
                    return try AttachmentDraftStager.stageMedia(from: url, kind: .video)
                }
            } else if parent.capabilities.allows(.photo),
                      let image = (info[.editedImage] ?? info[.originalImage]) as? UIImage,
                      let cgImage = image.cgImage {
                let photo = CameraPhotoPayload(image: cgImage, orientation: image.imageOrientation.exifValue)
                operation = Task.detached(priority: .userInitiated) {
                    try Task.checkCancellation()
                    return try photo.stage()
                }
            } else {
                parent.onError(AttachmentImportError.unreadable)
                return
            }
            parent.onPreparing(true)
            stagingTask = Task { [weak self] in
                do {
                    let draft = try await withTaskCancellationHandler {
                        try await operation.value
                    } onCancel: { operation.cancel() }
                    guard !Task.isCancelled, let self, self.isActive, !self.didComplete else {
                        AttachmentDraftStager.discard(draft)
                        return
                    }
                    self.stagingTask = nil
                    self.parent.onPreparing(false)
                    guard self.parent.capabilities.allows(draft.kind == .photo ? .photo : .video) else {
                        AttachmentDraftStager.discard(draft)
                        self.parent.onError(AttachmentImportError.unreadable)
                        return
                    }
                    self.didComplete = true
                    self.parent.onComplete(draft)
                } catch {
                    guard !Task.isCancelled, let self, self.isActive else { return }
                    self.stagingTask = nil
                    self.parent.onPreparing(false)
                    self.parent.onError(error)
                }
            }
        }
    }
}

/// CGImage is immutable; the wrapper crosses only to one background encoder.
/// UIImage and mutable UIKit state never leave the main actor.
private struct CameraPhotoPayload: @unchecked Sendable {
    let image: CGImage
    let orientation: Int

    func stage() throws -> PendingFileAttachment {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw AttachmentImportError.unreadable
        }
        CGImageDestinationAddImage(destination, image, [
            kCGImageDestinationLossyCompressionQuality: 0.9,
            kCGImagePropertyOrientation: orientation,
        ] as CFDictionary)
        guard CGImageDestinationFinalize(destination), data.length > 0 else { throw AttachmentImportError.unreadable }
        guard Int64(data.length) <= MessagingAttachmentLimits.maximumUploadBytes else { throw AttachmentImportError.tooLarge }
        try Task.checkCancellation()
        let fileName = "camera-\(UUID().uuidString).jpg"
        let url = try AttachmentDraftStager.stage(data: data as Data, fileName: fileName)
        let swapsDimensions = (5...8).contains(orientation)
        return PendingFileAttachment(kind: .photo, fileURL: url, mimeType: "image/jpeg",
                                     fileName: fileName, byteCount: Int64(data.length),
                                     width: swapsDimensions ? image.height : image.width,
                                     height: swapsDimensions ? image.width : image.height)
    }
}

private extension UIImage.Orientation {
    var exifValue: Int {
        switch self {
        case .up: 1
        case .upMirrored: 2
        case .down: 3
        case .downMirrored: 4
        case .leftMirrored: 5
        case .right: 6
        case .rightMirrored: 7
        case .left: 8
        @unknown default: 1
        }
    }
}
#endif
