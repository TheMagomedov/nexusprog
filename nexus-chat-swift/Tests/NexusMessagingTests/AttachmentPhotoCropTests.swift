import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import NexusMessaging

@Suite("Photo crop geometry and owned output")
struct AttachmentPhotoCropTests {
    @Test("Aspect fill maps a portrait square crop to its visible source region")
    func aspectFillMapping() throws {
        let image = CGSize(width: 100, height: 200)
        let viewport = CGSize(width: 100, height: 100)
        let center = try #require(AttachmentPhotoCropGeometry.normalizedRect(image: image, viewport: viewport, zoom: 1, translation: .zero))
        #expect(center == CGRect(x: 0, y: 0.25, width: 1, height: 0.5))
        let top = try #require(AttachmentPhotoCropGeometry.normalizedRect(image: image, viewport: viewport, zoom: 1,
                                                                         translation: CGSize(width: 999, height: 999)))
        #expect(top == CGRect(x: 0, y: 0, width: 1, height: 0.5))
        let bottom = try #require(AttachmentPhotoCropGeometry.normalizedRect(image: image, viewport: viewport, zoom: 1,
                                                                            translation: CGSize(width: -999, height: -999)))
        #expect(bottom == CGRect(x: 0, y: 0.5, width: 1, height: 0.5))
    }

    @Test("Invalid geometry cannot create an oversized or non-finite crop")
    func invalidGeometry() throws {
        #expect(AttachmentPhotoCropGeometry.normalizedRect(image: .zero, viewport: CGSize(width: 100, height: 100), zoom: 1, translation: .zero) == nil)
        let rect = try #require(AttachmentPhotoCropGeometry.normalizedRect(image: CGSize(width: 100, height: 100),
            viewport: CGSize(width: 100, height: 100), zoom: .infinity, translation: CGSize(width: CGFloat.nan, height: CGFloat.infinity)))
        #expect(rect == CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    @Test("Saving normalizes orientation, creates a JPEG copy and preserves the original")
    func ownedCopyPreservesOriginalAndOrientation() throws {
        let data = try sourceJPEG(orientation: 6)
        let original = try AttachmentDraftStager.stage(data: data, fileName: "crop-source-\(UUID().uuidString).jpg")
        defer { AttachmentDraftStager.discardOwnedFile(at: original) }
        let preview = try AttachmentPhotoCrop.preview(at: original)
        #expect(preview.width == 60)
        #expect(preview.height == 120)
        let draft = try AttachmentPhotoCrop.stage(from: original,
            rect: CGRect(x: 0, y: 0.25, width: 1, height: 0.5), highQuality: true)
        defer { AttachmentDraftStager.discard(draft) }
        #expect(draft.fileURL != original)
        #expect(AttachmentDraftStager.isOwnedDraftFile(draft.fileURL))
        #expect(draft.width == 60 && draft.height == 60)
        #expect(draft.mimeType == "image/jpeg")
        #expect(draft.byteCount == AttachmentDraftStager.fileByteCount(draft.fileURL))
        #expect(try Data(contentsOf: original) == data)
        let result = try AttachmentPhotoCrop.preview(at: draft.fileURL)
        #expect(result.width == 60 && result.height == 60)
    }

    private func sourceJPEG(orientation: Int) throws -> Data {
        let context = try #require(CGContext(data: nil, width: 120, height: 60, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 0.15, green: 0.35, blue: 0.7, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 120, height: 60))
        let image = try #require(context.makeImage())
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }
}
