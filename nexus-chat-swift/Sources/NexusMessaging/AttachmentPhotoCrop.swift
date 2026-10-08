import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum AttachmentPhotoCropGeometry {
    /// Describes the visible crop after a fill-scaled image is panned/zoomed.
    /// Clamp translation so saving never invents pixels outside the image.
    static func normalizedRect(image: CGSize, viewport: CGSize,
                               zoom: CGFloat, translation: CGSize) -> CGRect? {
        guard image.width.isFinite, image.height.isFinite,
              viewport.width.isFinite, viewport.height.isFinite,
              image.width > 0, image.height > 0,
              viewport.width > 0, viewport.height > 0 else { return nil }
        let zoom = zoom.isFinite ? min(4, max(1, zoom)) : 1
        let scale = max(viewport.width / image.width, viewport.height / image.height) * zoom
        let offset = boundedTranslation(image: image, viewport: viewport, zoom: zoom, translation: translation)
        let width = min(1, viewport.width / scale / image.width)
        let height = min(1, viewport.height / scale / image.height)
        let x = min(1 - width, max(0, 0.5 - width / 2 - offset.width / scale / image.width))
        let y = min(1 - height, max(0, 0.5 - height / 2 - offset.height / scale / image.height))
        return CGRect(x: x, y: y, width: width, height: height)
    }

    static func boundedTranslation(image: CGSize, viewport: CGSize,
                                   zoom: CGFloat, translation: CGSize) -> CGSize {
        guard image.width > 0, image.height > 0 else { return .zero }
        let scale = max(viewport.width / image.width, viewport.height / image.height) * zoom
        let dx = max(0, (image.width * scale - viewport.width) / 2)
        let dy = max(0, (image.height * scale - viewport.height) / 2)
        return CGSize(width: translation.width.isFinite ? min(dx, max(-dx, translation.width)) : 0,
                      height: translation.height.isFinite ? min(dy, max(-dy, translation.height)) : 0)
    }
}

enum AttachmentPhotoCrop {
    static func preview(at url: URL, maximumDimension: Int = 1_400,
                        access: ComposerMediaPreviewAccess? = nil) throws -> CGImage {
        let url = try SelectedAttachmentPreview.validatedURL(url, access: access)
        guard let source = CGImageSourceCreateWithURL(url as CFURL,
            [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) == 1,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: min(4_096, max(1, maximumDimension)),
                kCGImageSourceShouldCacheImmediately: true,
              ] as CFDictionary) else { throw AttachmentImportError.unreadable }
        _ = try SelectedAttachmentPreview.validatedURL(url, access: access)
        return image
    }

    static func stage(from url: URL, rect: CGRect, highQuality: Bool,
                      access: ComposerMediaPreviewAccess? = nil) throws -> PendingFileAttachment {
        guard rect.minX.isFinite, rect.minY.isFinite, rect.width.isFinite, rect.height.isFinite,
              rect.width > 0, rect.height > 0 else { throw AttachmentImportError.unreadable }
        try Task.checkCancellation()
        let image = try preview(at: url, maximumDimension: highQuality ? 4_096 : 1_600, access: access)
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let pixels = CGRect(x: rect.minX * CGFloat(image.width), y: rect.minY * CGFloat(image.height),
                            width: rect.width * CGFloat(image.width), height: rect.height * CGFloat(image.height))
            .integral.intersection(bounds)
        guard !pixels.isNull, pixels.width >= 1, pixels.height >= 1,
              let cropped = image.cropping(to: pixels) else { throw AttachmentImportError.unreadable }
        try Task.checkCancellation()
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw AttachmentImportError.unreadable
        }
        CGImageDestinationAddImage(destination, cropped,
                                  [kCGImageDestinationLossyCompressionQuality: highQuality ? 0.92 : 0.82] as CFDictionary)
        guard CGImageDestinationFinalize(destination), data.length > 0 else { throw AttachmentImportError.unreadable }
        guard Int64(data.length) <= MessagingAttachmentLimits.maximumUploadBytes else { throw AttachmentImportError.tooLarge }
        try Task.checkCancellation()
        _ = try SelectedAttachmentPreview.validatedURL(url, access: access)
        let fileName = "edited-\(UUID().uuidString).jpg"
        let output = try AttachmentDraftStager.stage(data: data as Data, fileName: fileName)
        return PendingFileAttachment(kind: .photo, fileURL: output, mimeType: "image/jpeg",
                                     fileName: fileName, byteCount: Int64(data.length),
                                     width: cropped.width, height: cropped.height)
    }
}
