import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import NexusMessaging

@Suite("Selected local attachment inspection", .serialized)
struct SelectedAttachmentPreviewTests {
    @Test("inspection accepts the staged copy without moving or deleting it")
    func stagedFileIsReadOnlyInput() throws {
        let contents = Data("selected document".utf8)
        let url = try AttachmentDraftStager.stage(data: contents, fileName: "preview-\(UUID()).txt")
        defer { AttachmentDraftStager.discardOwnedFile(at: url) }
        #expect(try SelectedAttachmentPreview.validatedURL(url) == url.standardizedFileURL)
        #expect(try Data(contentsOf: url) == contents)
    }

    @Test("inspection rejects remote, foreign, missing and empty files")
    func rejectsFilesOutsideTheOwnedSelection() throws {
        let foreign = FileManager.default.temporaryDirectory.appendingPathComponent("foreign-preview-\(UUID()).txt")
        try Data("foreign".utf8).write(to: foreign)
        defer { try? FileManager.default.removeItem(at: foreign) }
        let missing = try AttachmentDraftStager.makeVoiceDraftURL()
        let empty = try AttachmentDraftStager.stage(data: Data(), fileName: "empty-preview-\(UUID()).txt")
        defer { AttachmentDraftStager.discardOwnedFile(at: empty) }
        for url in [URL(string: "https://example.com/photo.jpg")!, foreign, missing, empty] {
            #expect(throws: (any Error).self) {
                _ = try SelectedAttachmentPreview.validatedURL(url)
            }
        }
        #expect(try Data(contentsOf: foreign) == Data("foreign".utf8))
    }

    @Test("an owned-directory symlink cannot expose an unrelated file")
    func rejectsSymlinkEscape() throws {
        let foreign = FileManager.default.temporaryDirectory.appendingPathComponent("private-preview-\(UUID()).txt")
        try Data("do not inspect".utf8).write(to: foreign)
        let link = try AttachmentDraftStager.makeVoiceDraftURL()
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: foreign)
        defer {
            try? FileManager.default.removeItem(at: link)
            try? FileManager.default.removeItem(at: foreign)
        }
        #expect(throws: (any Error).self) {
            _ = try SelectedAttachmentPreview.validatedURL(link)
        }
        #expect(try Data(contentsOf: foreign) == Data("do not inspect".utf8))
    }

    @Test("thumbnail respects orientation and a bounded pixel size without altering the source")
    func thumbnailDownsamplesAndOrients() throws {
        let url = try AttachmentDraftStager.stage(data: Data([0]), fileName: "photo-preview-\(UUID()).jpg")
        defer { AttachmentDraftStager.discardOwnedFile(at: url) }
        let context = try #require(CGContext(
            data: nil, width: 1024, height: 512, bitsPerComponent: 8,
            bytesPerRow: 1024 * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1024, height: 512))
        let image = try #require(context.makeImage())
        let destination = try #require(CGImageDestinationCreateWithURL(
            url as CFURL, UTType.jpeg.identifier as CFString, 1, nil
        ))
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: 6] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        let original = try Data(contentsOf: url)

        let thumbnail = try SelectedAttachmentPreview.photoThumbnail(at: url, maximumPixelDimension: 128)
        #expect(thumbnail.width == 64)
        #expect(thumbnail.height == 128)
        #expect(try Data(contentsOf: url) == original)
        let bounded = try SelectedAttachmentPreview.photoThumbnail(at: url, maximumPixelDimension: 100_000)
        #expect(max(bounded.width, bounded.height) <= 512)
    }

    @Test("invalid image data remains a removable selected file")
    func invalidPhotoDoesNotConsumeTheDraft() throws {
        let data = Data("not a photo".utf8)
        let url = try AttachmentDraftStager.stage(data: data, fileName: "bad-photo-\(UUID()).jpg")
        defer { AttachmentDraftStager.discardOwnedFile(at: url) }
        #expect(throws: (any Error).self) {
            _ = try SelectedAttachmentPreview.photoThumbnail(at: url)
        }
        #expect(try Data(contentsOf: url) == data)
    }
}
