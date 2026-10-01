#if DEBUG && targetEnvironment(simulator)
import Foundation
import UIKit

/// Opt-in, run-isolated UI fixture. It never imports a real user file.
enum SelectedAttachmentPreviewFixture {
    static func makeIfRequested() throws -> PendingFileAttachment? {
        let process = ProcessInfo.processInfo
        guard process.arguments.contains("--nexus-ui-preview-selected-attachment"),
              process.arguments.contains("--nexus-ui-preview"),
              process.arguments.contains("--nexus-ui-auth-signed-out"),
              process.environment["NEXUS_UI_TEST_PREVIEW"] == "1",
              process.environment["NEXUS_UI_TEST_AUTH_MODE"] == "signed-out",
              let runID = process.environment["NEXUS_UI_TEST_AUTH_RUN_ID"],
              UUID(uuidString: runID) != nil
        else { return nil }

        if process.arguments.contains("--nexus-ui-preview-selected-attachment-document") {
            let data = Data("Документ для локальной проверки вложения.\nЭтот файл создан только для UI-теста.".utf8)
            let url = try AttachmentDraftStager.stage(
                data: data, fileName: "preview-document-\(UUID()).txt"
            )
            return PendingFileAttachment(
                kind: .document, fileURL: url, mimeType: "text/plain",
                fileName: "Локальный документ.txt", byteCount: Int64(data.count)
            )
        }

        let size = CGSize(width: 320, height: 200)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let data = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor(red: 0.15, green: 0.40, blue: 0.72, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(red: 0.98, green: 0.74, blue: 0.22, alpha: 1).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 120, y: 60, width: 80, height: 80))
        }
        let url = try AttachmentDraftStager.stage(data: data, fileName: "preview-photo-\(UUID()).png")
        return PendingFileAttachment(
            kind: .photo, fileURL: url, mimeType: "image/png",
            fileName: "Локальное фото.png", byteCount: Int64(data.count),
            width: Int(size.width), height: Int(size.height)
        )
    }
}
#endif
