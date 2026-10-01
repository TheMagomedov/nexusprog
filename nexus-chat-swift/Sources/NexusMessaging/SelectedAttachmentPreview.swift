import AVFoundation
import CoreGraphics
import Foundation
import ImageIO

/// Inspection only reads the app-owned copy created by the importer/recorder.
/// It never opens an arbitrary URL or acquires a new security-scoped resource.
enum SelectedAttachmentPreview {
    static func validatedURL(_ url: URL) throws -> URL {
        guard AttachmentDraftStager.isOwnedDraftFile(url) else {
            throw AttachmentImportError.unreadable
        }
        let values = try url.resourceValues(forKeys: [
            .isRegularFileKey, .isReadableKey, .fileSizeKey,
        ])
        guard values.isRegularFile == true, values.isReadable != false,
              let size = values.fileSize, size > 0
        else { throw AttachmentImportError.unreadable }
        return url.standardizedFileURL
    }

    /// Decode a display-sized thumbnail, never the full-resolution photo.
    /// This synchronous operation is invoked from the detached thumbnail task.
    static func photoThumbnail(at url: URL, maximumPixelDimension: Int = 192) throws -> CGImage {
        let url = try validatedURL(url)
        guard let source = CGImageSourceCreateWithURL(
            url as CFURL,
            [kCGImageSourceShouldCache: false] as CFDictionary
        ), let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
            as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0, height > 0, width <= 32_768, height <= 32_768,
              width <= 120_000_000 / height
        else { throw AttachmentImportError.unreadable }
        try Task.checkCancellation()
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, min(512, maximumPixelDimension)),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(
            source, 0, options as CFDictionary
        ) else { throw AttachmentImportError.unreadable }
        return image
    }

    static func videoThumbnail(at url: URL) async throws -> CGImage {
        let url = try validatedURL(url)
        let generation = VideoThumbnailGeneration(url: url)
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await generation.image()
        } onCancel: {
            generation.cancel()
        }
    }
}

/// The generator is configured before publication and never mutated afterward.
/// Its documented cancellation entry point must be callable while asynchronous
/// image generation is suspended; no mutable Swift state crosses that boundary.
private final class VideoThumbnailGeneration: @unchecked Sendable {
    private let generator: AVAssetImageGenerator

    init(url: URL) {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 192, height: 192)
        self.generator = generator
    }

    func image() async throws -> CGImage {
        try await generator.image(at: .zero).image
    }

    func cancel() { generator.cancelAllCGImageGeneration() }
}
