import CoreGraphics
import Foundation
import ImageIO
import NexusDomain
import NexusPersistence
import Testing
import UniformTypeIdentifiers
@testable import NexusMessaging

@Suite("Exact durable composer preview access")
struct ComposerMediaPreviewAccessTests {
    @Test func durablePhotoCanBeInspectedAndCroppedWithoutChangingItsPersistenceIdentity() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let data = try photoData()
        let input = root.appendingPathComponent("input.jpg")
        try data.write(to: input)
        let db = try NexusDatabase(path: root.appendingPathComponent("test.sqlite").path)
        let record = try await db.saveComposerMediaDraft(accountID: AccountID("owner"), chatID: ChatID("chat"),
            id: UUID(), sources: [.init(fileURL: input, byteCount: Int64(data.count))], payload: Data([1]))
        let url = try #require(record.files.first?.fileURL)
        #expect(!AttachmentDraftStager.isOwnedDraftFile(url))
        #expect(throws: (any Error).self) { _ = try SelectedAttachmentPreview.validatedURL(url) }
        let access = ComposerMediaPreviewAccess()
        access.replace(with: draft(url))
        #expect(try SelectedAttachmentPreview.validatedURL(url, access: access) == url)
        let thumbnail = try SelectedAttachmentPreview.photoThumbnail(at: url, maximumPixelDimension: 64, access: access)
        #expect(thumbnail.width == 64 && thumbnail.height == 32)
        let cropped = try AttachmentPhotoCrop.stage(from: url, rect: CGRect(x: 0.25, y: 0, width: 0.5, height: 1),
                                                   highQuality: true, access: access)
        defer { AttachmentDraftStager.discard(cropped) }
        #expect(cropped.width == 40 && cropped.height == 40)
        #expect(cropped.fileURL != url)
        #expect(try Data(contentsOf: url) == data)
        #expect(try await db.composerMediaDraft(accountID: AccountID("owner"), chatID: ChatID("chat"))?.files.first?.fileURL == url)
    }

    @Test func exactGrantDoesNotExposeOtherFilesOrSurviveReplacementAndRevocation() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = root.appendingPathComponent("first.jpg"), second = root.appendingPathComponent("second.jpg")
        try Data([1, 2]).write(to: first)
        try Data([3, 4]).write(to: second)
        let access = ComposerMediaPreviewAccess()
        access.replace(with: draft(first))
        #expect(try SelectedAttachmentPreview.validatedURL(first, access: access) == first)
        #expect(throws: (any Error).self) { _ = try SelectedAttachmentPreview.validatedURL(second, access: access) }
        access.replace(with: draft(second))
        #expect(throws: (any Error).self) { _ = try SelectedAttachmentPreview.validatedURL(first, access: access) }
        access.clear()
        #expect(throws: (any Error).self) { _ = try SelectedAttachmentPreview.validatedURL(second, access: access) }
        access.replace(with: draft(first))
        access.revoke()
        access.replace(with: draft(second)) // late producer cannot revive revoked account access
        #expect(throws: (any Error).self) { _ = try SelectedAttachmentPreview.validatedURL(second, access: access) }
        let temporary = try AttachmentDraftStager.stage(data: Data([1]), fileName: "revoked-\(UUID()).jpg")
        defer { AttachmentDraftStager.discardOwnedFile(at: temporary) }
        #expect(throws: (any Error).self) { _ = try SelectedAttachmentPreview.validatedURL(temporary, access: access) }
    }

    @Test func grantedFileCannotBeReplacedWithASymlinkOrDifferentSize() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let selected = root.appendingPathComponent("selected.jpg"), foreign = root.appendingPathComponent("foreign.jpg")
        try Data([1, 2]).write(to: selected)
        try Data([3, 4]).write(to: foreign)
        let access = ComposerMediaPreviewAccess()
        access.replace(with: draft(selected))
        try Data([1, 2, 3]).write(to: selected)
        #expect(throws: (any Error).self) { _ = try SelectedAttachmentPreview.validatedURL(selected, access: access) }
        try FileManager.default.removeItem(at: selected)
        try FileManager.default.createSymbolicLink(at: selected, withDestinationURL: foreign)
        #expect(throws: (any Error).self) { _ = try SelectedAttachmentPreview.validatedURL(selected, access: access) }
        #expect(try Data(contentsOf: foreign) == Data([3, 4]))
    }

    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("nexus-preview-access-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    private func draft(_ url: URL) -> MessagingComposerMediaDraft {
        .init(id: UUID(), attachments: [.init(kind: .photo, localFileURL: url, mimeType: "image/jpeg",
                                             fileName: "photo.jpg", width: 80, height: 40)])
    }
    private func photoData() throws -> Data {
        let context = try #require(CGContext(data: nil, width: 80, height: 40, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.7, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 80, height: 40))
        let image = try #require(context.makeImage())
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }
}
