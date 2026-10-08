import AVFoundation
import CoreGraphics
import Foundation
import ImageIO

/// Inspection only reads the app-owned copy created by the importer/recorder.
/// It never opens an arbitrary URL or acquires a new security-scoped resource.
enum SelectedAttachmentPreview {
    static func validatedURL(_ url: URL, access: ComposerMediaPreviewAccess? = nil) throws -> URL {
        guard url.isFileURL, access?.allowsTemporaryPreviews != false else { throw AttachmentImportError.unreadable }
        let values = try url.resourceValues(forKeys: [
            .isRegularFileKey, .isSymbolicLinkKey, .isReadableKey, .fileSizeKey,
        ])
        let parent = try url.deletingLastPathComponent().resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true, values.isReadable != false,
              parent.isDirectory == true, parent.isSymbolicLink != true,
              let size = values.fileSize, size > 0,
              AttachmentDraftStager.isOwnedDraftFile(url) || access?.permits(url, byteCount: Int64(size)) == true
        else { throw AttachmentImportError.unreadable }
        return url.standardizedFileURL
    }

    /// Decode a display-sized thumbnail, never the full-resolution photo.
    /// This synchronous operation is invoked from the detached thumbnail task.
    static func photoThumbnail(at url: URL, maximumPixelDimension: Int = 192,
                               access: ComposerMediaPreviewAccess? = nil) throws -> CGImage {
        let url = try validatedURL(url, access: access)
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
        _ = try validatedURL(url, access: access)
        return image
    }

    static func videoThumbnail(at url: URL, access: ComposerMediaPreviewAccess? = nil) async throws -> CGImage {
        let url = try validatedURL(url, access: access)
        let generation = VideoThumbnailGeneration(url: url)
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            let image = try await generation.image()
            _ = try validatedURL(url, access: access)
            return image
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
