import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A file-backed story draft. The original selection and its bounded preview
/// live in an app-owned temporary directory and can therefore be cleaned up
/// without risking a user-owned Photos/File Provider resource.
struct PreparedStoryMedia: Sendable {
    let fileURL: URL
    let previewFileURL: URL?
    let mimeType: String
    let kind: StoryMediaKind

    func removeTemporaryFile() {
        StoryMediaDraftStager.discard(self)
    }
}

/// Imports a picker result without materializing the complete asset as Data.
///
/// The source is checked before copy and the owned copy is verified again to
/// fail closed if a provider mutates its temporary file during import. Images
/// also receive a display-sized preview, so SwiftUI never decodes a 48 MP photo
/// merely to fill the story composer.
enum StoryMediaDraftStager {
    static let maximumPreviewPixelDimension = 2_048
    static let maximumSourcePixelCount: Int64 = 200_000_000

    private static let directoryName = "NexusStoryDrafts"
    private static let staleFileGrace: TimeInterval = 24 * 60 * 60

    static func stage(
        from source: URL,
        kind: StoryMediaKind,
        maximumBytes: Int = LiveNexusStoriesAPI.maximumUploadBytes
    ) throws -> PreparedStoryMedia {
        try Task.checkCancellation()
        guard source.isFileURL, kind == .image || kind == .video else {
            throw StoriesContractError.unsupportedMedia
        }

        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }

        let values: URLResourceValues
        do {
            values = try source.resourceValues(forKeys: [
                .isRegularFileKey,
                .isReadableKey,
                .isSymbolicLinkKey,
                .fileSizeKey,
                .contentTypeKey,
            ])
        } catch {
            throw StoriesContractError.unsupportedMedia
        }

        guard values.isRegularFile == true,
              values.isReadable != false,
              values.isSymbolicLink != true,
              let sourceByteCount = values.fileSize,
              sourceByteCount > 0
        else { throw StoriesContractError.unsupportedMedia }

        let byteLimit = max(1, maximumBytes)
        guard sourceByteCount <= byteLimit else {
            throw StoriesContractError.fileTooLarge(maxBytes: byteLimit)
        }

        let expectedType: UTType = kind == .image ? .image : .movie
        let fallbackType: UTType = kind == .image ? .jpeg : .quickTimeMovie
        let contentType = values.contentType
            ?? UTType(filenameExtension: source.pathExtension)
            ?? fallbackType
        guard contentType.conforms(to: expectedType) else {
            throw StoriesContractError.unsupportedMedia
        }

        let fileExtension = contentType.preferredFilenameExtension
            ?? (kind == .image ? "jpg" : "mov")
        let directory = try ownedDirectory()
        let identifier = UUID().uuidString
        let destination = directory
            .appendingPathComponent("story-\(identifier)")
            .appendingPathExtension(fileExtension)
        let previewDestination = kind == .image
            ? directory
                .appendingPathComponent("story-preview-\(identifier)")
                .appendingPathExtension("jpg")
            : nil

        do {
            try FileManager.default.copyItem(at: source, to: destination)
            try Task.checkCancellation()
            let copiedValues = try destination.resourceValues(forKeys: [
                .isRegularFileKey,
                .isSymbolicLinkKey,
                .fileSizeKey,
            ])
            guard copiedValues.isRegularFile == true,
                  copiedValues.isSymbolicLink != true,
                  copiedValues.fileSize == sourceByteCount,
                  sourceByteCount <= byteLimit
            else { throw StoriesContractError.unsupportedMedia }
            try applyCompleteFileProtection(to: destination)

            if let previewDestination {
                try createBoundedImagePreview(
                    source: destination,
                    destination: previewDestination
                )
                try applyCompleteFileProtection(to: previewDestination)
            }

            return PreparedStoryMedia(
                fileURL: destination,
                previewFileURL: previewDestination,
                mimeType: contentType.preferredMIMEType
                    ?? (kind == .image ? "image/jpeg" : "video/quicktime"),
                kind: kind
            )
        } catch is CancellationError {
            discardOwnedFile(destination)
            if let previewDestination { discardOwnedFile(previewDestination) }
            throw CancellationError()
        } catch let error as StoriesContractError {
            discardOwnedFile(destination)
            if let previewDestination { discardOwnedFile(previewDestination) }
            throw error
        } catch {
            discardOwnedFile(destination)
            if let previewDestination { discardOwnedFile(previewDestination) }
            throw StoriesContractError.unsupportedMedia
        }
    }

    static func discard(_ media: PreparedStoryMedia) {
        discardOwnedFile(media.fileURL)
        if let previewFileURL = media.previewFileURL {
            discardOwnedFile(previewFileURL)
        }
    }

    static func isOwnedDraftFile(_ source: URL) -> Bool {
        guard source.isFileURL else { return false }
        let url = source.standardizedFileURL
        let parent = url.deletingLastPathComponent()
        guard parent == expectedDirectory(),
              isGeneratedDraftFilename(url.lastPathComponent)
        else { return false }

        let parentValues = try? parent.resourceValues(forKeys: [
            .isDirectoryKey, .isSymbolicLinkKey,
        ])
        guard parentValues?.isDirectory == true,
              parentValues?.isSymbolicLink != true
        else { return false }

        if FileManager.default.fileExists(atPath: url.path) {
            let values = try? url.resourceValues(forKeys: [
                .isRegularFileKey, .isSymbolicLinkKey,
            ])
            guard values?.isRegularFile == true,
                  values?.isSymbolicLink != true,
                  url.resolvingSymlinksInPath().deletingLastPathComponent()
                    == parent.resolvingSymlinksInPath()
            else { return false }
        }
        return true
    }

    private static func isGeneratedDraftFilename(_ value: String) -> Bool {
        let filename = value as NSString
        let stem = filename.deletingPathExtension
        let identifier: Substring
        if stem.hasPrefix("story-preview-") {
            identifier = stem.dropFirst("story-preview-".count)
        } else if stem.hasPrefix("story-") {
            identifier = stem.dropFirst("story-".count)
        } else {
            return false
        }
        return !filename.pathExtension.isEmpty
            && UUID(uuidString: String(identifier)) != nil
    }

    private static func createBoundedImagePreview(
        source: URL,
        destination: URL
    ) throws {
        let sourceOptions = [
            kCGImageSourceShouldCache: false,
        ] as CFDictionary
        guard let imageSource = CGImageSourceCreateWithURL(
            source as CFURL,
            sourceOptions
        ), CGImageSourceGetCount(imageSource) > 0,
        let properties = CGImageSourceCopyPropertiesAtIndex(
            imageSource,
            0,
            nil
        ) as? [CFString: Any],
        let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
        let height = properties[kCGImagePropertyPixelHeight] as? NSNumber,
        width.intValue > 0,
        height.intValue > 0,
        width.int64Value <= maximumSourcePixelCount,
        height.int64Value <= maximumSourcePixelCount,
        width.int64Value * height.int64Value <= maximumSourcePixelCount
        else { throw StoriesContractError.unsupportedMedia }

        let thumbnailOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPreviewPixelDimension,
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(
            imageSource,
            0,
            thumbnailOptions
        ), let imageDestination = CGImageDestinationCreateWithURL(
            destination as CFURL,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else { throw StoriesContractError.unsupportedMedia }

        CGImageDestinationAddImage(
            imageDestination,
            thumbnail,
            [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary
        )
        guard CGImageDestinationFinalize(imageDestination) else {
            throw StoriesContractError.unsupportedMedia
        }
        let values = try destination.resourceValues(forKeys: [
            .isRegularFileKey, .fileSizeKey,
        ])
        guard values.isRegularFile == true,
              let byteCount = values.fileSize,
              byteCount > 0
        else { throw StoriesContractError.unsupportedMedia }
    }

    private static func ownedDirectory() throws -> URL {
        let directory = expectedDirectory()
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        let values = try directory.resourceValues(forKeys: [
            .isDirectoryKey, .isSymbolicLinkKey,
        ])
        guard values.isDirectory == true, values.isSymbolicLink != true else {
            throw StoriesContractError.unsupportedMedia
        }
        cleanupStaleOwnedFiles(in: directory)
        #if os(iOS)
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.complete],
            ofItemAtPath: directory.path
        )
        #endif
        return directory
    }

    private static func cleanupStaleOwnedFiles(in directory: URL) {
        let cutoff = Date().addingTimeInterval(-staleFileGrace)
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [
                .isRegularFileKey,
                .isSymbolicLinkKey,
                .contentModificationDateKey,
            ],
            options: [.skipsHiddenFiles]
        ) else { return }
        for child in children {
            let file = child.standardizedFileURL
            guard file.deletingLastPathComponent() == directory,
                  isGeneratedDraftFilename(file.lastPathComponent),
                  let values = try? file.resourceValues(forKeys: [
                      .isRegularFileKey,
                      .isSymbolicLinkKey,
                      .contentModificationDateKey,
                  ]),
                  values.isRegularFile == true,
                  values.isSymbolicLink != true,
                  (values.contentModificationDate ?? .distantFuture) < cutoff,
                  file.resolvingSymlinksInPath().deletingLastPathComponent()
                      == directory.resolvingSymlinksInPath()
            else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }

    private static func expectedDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent(directoryName, isDirectory: true)
            .standardizedFileURL
    }

    private static func applyCompleteFileProtection(to url: URL) throws {
        guard isOwnedDraftFile(url) else {
            throw StoriesContractError.unsupportedMedia
        }
        #if os(iOS)
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.complete],
            ofItemAtPath: url.path
        )
        #endif
    }

    private static func discardOwnedFile(_ source: URL) {
        guard isOwnedDraftFile(source) else { return }
        try? FileManager.default.removeItem(at: source.standardizedFileURL)
    }
}
