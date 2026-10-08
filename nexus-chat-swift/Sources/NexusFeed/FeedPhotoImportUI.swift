import Foundation
import ImageIO

#if canImport(PhotosUI)
import CoreTransferable
import PhotosUI
import UniformTypeIdentifiers

/// Receive a borrowed file so its byte size can be checked before allocation.
/// Only the resized JPEG crosses into the draft repository; EXIF location and
/// the original full-resolution asset are never copied into the feed store.
struct FeedUIPhotoTransfer: Transferable, Sendable {
    let data: Data
    let width: Int
    let height: Int

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            let url = received.file
            let task = Task.detached(priority: .userInitiated) {
                try FeedUIPhotoEncoder.encode(at: url)
            }
            let result = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
            try Task.checkCancellation()
            return result
        }
    }
}

private enum FeedUIPhotoEncoder {
    static func encode(at url: URL) throws -> FeedUIPhotoTransfer {
        try Task.checkCancellation()
        let properties = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard properties.isRegularFile == true,
              let byteCount = properties.fileSize, byteCount > 0
        else { throw FeedPhotoUIError.unreadable }
        guard byteCount <= 12 * 1_024 * 1_024 else { throw FeedPhotoUIError.tooLarge }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [
            kCGImageSourceShouldCache: false,
        ] as CFDictionary),
              let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (metadata[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (metadata[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0, height > 0, width <= 32_768, height <= 32_768,
              width <= 120_000_000 / height
        else { throw FeedPhotoUIError.unreadable }
        try Task.checkCancellation()
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1_600,
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary) else { throw FeedPhotoUIError.unreadable }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw FeedPhotoUIError.unreadable }
        CGImageDestinationAddImage(destination, image, [
            kCGImageDestinationLossyCompressionQuality: 0.82,
        ] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw FeedPhotoUIError.unreadable }
        try Task.checkCancellation()
        return FeedUIPhotoTransfer(data: data as Data, width: image.width, height: image.height)
    }
}
#endif

enum FeedPhotoUIError: LocalizedError {
    case unreadable
    case tooLarge

    var errorDescription: String? {
        switch self {
        case .unreadable: "Не удалось открыть фотографию. Попробуйте выбрать другую."
        case .tooLarge: "Фотография должна быть меньше 12 МБ."
        }
    }
}

#if canImport(PhotosUI)
struct FeedUIVideoTransfer: Transferable, Sendable {
    let data: Data
    let mimeType: String
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            let url = received.file
            let task = Task.detached(priority: .userInitiated) {
                let data = try FeedUIMediaImport.read(url)
                let type = UTType(filenameExtension: url.pathExtension)
                let mime = type?.conforms(to: .quickTimeMovie) == true ? "video/quicktime" : "video/mp4"
                return FeedUIVideoTransfer(data: data, mimeType: mime)
            }
            return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
        }
    }
}

enum FeedUIMediaImport {
    struct Audio: Sendable { let data: Data; let mimeType: String }
    static func audio(at url: URL) async throws -> Audio {
        let task = Task.detached(priority: .userInitiated) {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let mime: String
            switch url.pathExtension.lowercased() {
            case "m4a", "mp4": mime = "audio/mp4"
            case "mp3": mime = "audio/mpeg"
            case "wav", "wave": mime = "audio/wav"
            default: throw FeedPhotoUIError.unreadable
            }
            return Audio(data: try read(url), mimeType: mime)
        }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }
    static func read(_ url: URL) throws -> Data {
        try Task.checkCancellation()
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize, size > 0, size <= 64 * 1_024 * 1_024 else {
            throw FeedPhotoUIError.tooLarge
        }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        try Task.checkCancellation()
        guard !data.isEmpty, data.count <= 64 * 1_024 * 1_024 else { throw FeedPhotoUIError.tooLarge }
        return data
    }
}
#endif
