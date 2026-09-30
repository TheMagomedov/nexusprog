import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import NexusStories

@Suite("Story media draft staging", .serialized)
struct StoryMediaDraftStagerTests {
    @Test("Image import stays file-backed and creates a bounded preview")
    func imageImportCreatesBoundedPreview() throws {
        let source = FileManager.default.temporaryDirectory
            .appendingPathComponent("story-source-\(UUID().uuidString).jpg")
        try makeJPEG(width: 2_200, height: 20, at: source)
        defer { try? FileManager.default.removeItem(at: source) }

        let media = try StoryMediaDraftStager.stage(
            from: source,
            kind: .image
        )
        defer { media.removeTemporaryFile() }

        #expect(media.fileURL != source)
        #expect(media.kind == .image)
        #expect(media.mimeType == "image/jpeg")
        #expect(StoryMediaDraftStager.isOwnedDraftFile(media.fileURL))
        let previewURL = try #require(media.previewFileURL)
        #expect(StoryMediaDraftStager.isOwnedDraftFile(previewURL))

        let sourceDimensions = try imageDimensions(at: media.fileURL)
        let previewDimensions = try imageDimensions(at: previewURL)
        #expect(sourceDimensions.width == 2_200)
        #expect(max(previewDimensions.width, previewDimensions.height)
            <= StoryMediaDraftStager.maximumPreviewPixelDimension)

        media.removeTemporaryFile()
        #expect(!FileManager.default.fileExists(atPath: media.fileURL.path))
        #expect(!FileManager.default.fileExists(atPath: previewURL.path))
    }

    @Test("Oversized picker file is rejected before image decoding")
    func oversizedImportFailsClosed() throws {
        let source = FileManager.default.temporaryDirectory
            .appendingPathComponent("story-oversized-\(UUID().uuidString).jpg")
        try Data(repeating: 0xFF, count: 33).write(to: source, options: .atomic)
        defer { try? FileManager.default.removeItem(at: source) }

        #expect(throws: StoriesContractError.fileTooLarge(maxBytes: 32)) {
            try StoryMediaDraftStager.stage(
                from: source,
                kind: .image,
                maximumBytes: 32
            )
        }
    }

    @Test("Story cleanup never removes a caller-owned file")
    func cleanupRejectsForeignFiles() throws {
        let foreign = FileManager.default.temporaryDirectory
            .appendingPathComponent("foreign-story-\(UUID().uuidString).jpg")
        try Data([0x01]).write(to: foreign, options: .atomic)
        defer { try? FileManager.default.removeItem(at: foreign) }

        PreparedStoryMedia(
            fileURL: foreign,
            previewFileURL: nil,
            mimeType: "image/jpeg",
            kind: .image
        ).removeTemporaryFile()
        StoryMultipartFileBody(
            fileURL: foreign,
            byteCount: 1,
            boundary: "NexusBoundary-foreign"
        ).removeTemporaryFile()

        #expect(FileManager.default.fileExists(atPath: foreign.path))
    }

    @Test("Story cleanup rejects foreign names inside app temp directories")
    func cleanupRejectsForeignNamesInsideOwnedDirectories() throws {
        let roots = [
            FileManager.default.temporaryDirectory.appendingPathComponent(
                "NexusStoryDrafts",
                isDirectory: true
            ),
            FileManager.default.temporaryDirectory.appendingPathComponent(
                "NexusStoryUploadBodies",
                isDirectory: true
            ),
        ]
        for root in roots {
            try FileManager.default.createDirectory(
                at: root,
                withIntermediateDirectories: true
            )
        }
        let draftForeign = roots[0].appendingPathComponent("do-not-delete.jpg")
        let bodyForeign = roots[1].appendingPathComponent("do-not-delete.body")
        try Data([0x01]).write(to: draftForeign, options: .atomic)
        try Data([0x02]).write(to: bodyForeign, options: .atomic)
        defer {
            try? FileManager.default.removeItem(at: draftForeign)
            try? FileManager.default.removeItem(at: bodyForeign)
        }

        PreparedStoryMedia(
            fileURL: draftForeign,
            previewFileURL: nil,
            mimeType: "image/jpeg",
            kind: .image
        ).removeTemporaryFile()
        StoryMultipartFileBody(
            fileURL: bodyForeign,
            byteCount: 1,
            boundary: "NexusBoundary-foreign"
        ).removeTemporaryFile()

        #expect(FileManager.default.fileExists(atPath: draftForeign.path))
        #expect(FileManager.default.fileExists(atPath: bodyForeign.path))
    }

    @Test("Story janitors remove only stale generated files")
    func staleGeneratedFilesAreCollectedSafely() throws {
        let draftRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("NexusStoryDrafts", isDirectory: true)
        let bodyRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "NexusStoryUploadBodies",
                isDirectory: true
            )
        for root in [draftRoot, bodyRoot] {
            try FileManager.default.createDirectory(
                at: root,
                withIntermediateDirectories: true
            )
        }

        let staleDraft = draftRoot.appendingPathComponent(
            "story-\(UUID().uuidString.lowercased()).jpg"
        )
        let freshDraft = draftRoot.appendingPathComponent(
            "story-preview-\(UUID().uuidString.lowercased()).jpg"
        )
        let foreignDraft = draftRoot.appendingPathComponent(
            "story-keep-\(UUID().uuidString.lowercased()).jpg"
        )
        let staleBody = bodyRoot.appendingPathComponent(
            "multipart-\(UUID().uuidString.lowercased()).body"
        )
        let freshBody = bodyRoot.appendingPathComponent(
            "multipart-\(UUID().uuidString.lowercased()).body"
        )
        let foreignBody = bodyRoot.appendingPathComponent(
            "multipart-keep-\(UUID().uuidString.lowercased()).body"
        )
        let candidates = [
            staleDraft, freshDraft, foreignDraft,
            staleBody, freshBody, foreignBody,
        ]
        for candidate in candidates {
            try Data([0x01]).write(to: candidate, options: .atomic)
        }
        defer {
            for candidate in candidates {
                try? FileManager.default.removeItem(at: candidate)
            }
        }
        let old = Date(timeIntervalSinceNow: -25 * 60 * 60)
        for candidate in [staleDraft, foreignDraft, staleBody, foreignBody] {
            try FileManager.default.setAttributes(
                [.modificationDate: old],
                ofItemAtPath: candidate.path
            )
        }

        let source = FileManager.default.temporaryDirectory
            .appendingPathComponent("story-janitor-source-\(UUID()).jpg")
        try makeJPEG(width: 24, height: 24, at: source)
        defer { try? FileManager.default.removeItem(at: source) }
        let media = try StoryMediaDraftStager.stage(
            from: source,
            kind: .image
        )
        defer { media.removeTemporaryFile() }
        let multipart = try StoryMultipartFileBody.make(
            source: source,
            filename: "story.jpg",
            mimeType: "image/jpeg",
            boundary: "NexusBoundary-Janitor",
            maximumSourceBytes: 1_024 * 1_024
        )
        defer { multipart.removeTemporaryFile() }

        #expect(!FileManager.default.fileExists(atPath: staleDraft.path))
        #expect(!FileManager.default.fileExists(atPath: staleBody.path))
        #expect(FileManager.default.fileExists(atPath: freshDraft.path))
        #expect(FileManager.default.fileExists(atPath: freshBody.path))
        #expect(FileManager.default.fileExists(atPath: foreignDraft.path))
        #expect(FileManager.default.fileExists(atPath: foreignBody.path))
    }

    private func makeJPEG(width: Int, height: Int, at url: URL) throws {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else { throw TestImageError.cannotCreateImage }
        context.setFillColor(
            red: 0.08,
            green: 0.44,
            blue: 0.85,
            alpha: 1
        )
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithURL(
                url as CFURL,
                UTType.jpeg.identifier as CFString,
                1,
                nil
              )
        else { throw TestImageError.cannotCreateImage }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw TestImageError.cannotCreateImage
        }
    }

    private func imageDimensions(at url: URL) throws -> (
        width: Int,
        height: Int
    ) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(
                source,
                0,
                nil
              ) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = properties[kCGImagePropertyPixelHeight] as? NSNumber
        else { throw TestImageError.cannotReadImage }
        return (width.intValue, height.intValue)
    }
}

private enum TestImageError: Error {
    case cannotCreateImage
    case cannotReadImage
}
