import CoreGraphics
import NexusFeed
import SwiftUI
import Testing

@MainActor
struct FeedAvatarStyleTests {
    @Test("Feed avatars keep their vertical chat colors and one initial when a name changes")
    func chatAvatarStyle() throws {
        let account = try avatar("Анна", id: "profile-a")
        let renamed = try avatar("Маша Иванова", id: "profile-a")
        let singleLetter = try avatar("М", id: "profile-a")
        let otherAccount = try avatar("Анна", id: "profile-b")
        let saved = try avatar("Избранное", id: "profile-a", saved: true)

        // These samples lie safely inside the circle and outside the glyph.
        let left = try pixel(account, x: 12, y: 15)
        let right = try pixel(account, x: 51, y: 15)
        #expect(close(left, right, tolerance: 2))
        #expect(try close(left, pixel(renamed, x: 12, y: 15), tolerance: 2))
        #expect(try !close(left, pixel(otherAccount, x: 12, y: 15), tolerance: 20))

        // Allow for color interpolation between the stop and the first interior pixels.
        #expect(try close(pixel(account, x: 32, y: 3), SIMD3(160, 222, 126), tolerance: 10))
        #expect(try close(pixel(account, x: 32, y: 60), SIMD3(84, 203, 104), tolerance: 10))
        #expect(try close(pixel(saved, x: 32, y: 3), SIMD3(114, 213, 253), tolerance: 10))
        #expect(try close(pixel(saved, x: 32, y: 60), SIMD3(42, 158, 241), tolerance: 10))

        let originalName = try #require(account.dataProvider?.data)
        let renderedName = try #require(renamed.dataProvider?.data)
        let renderedInitial = try #require(singleLetter.dataProvider?.data)
        #expect(renderedName as Data == renderedInitial as Data)
        #expect(renderedName as Data != originalName as Data)
    }

    private func avatar(_ name: String, id: String, saved: Bool = false) throws -> CGImage {
        let renderer = ImageRenderer(content: FeedAvatarView(name: name, identity: id, size: 64, isSavedMessages: saved))
        renderer.scale = 1
        return try #require(renderer.cgImage)
    }

    private func pixel(_ image: CGImage, x: Int, y: Int) throws -> SIMD3<Int> {
        let sample = try #require(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                                                | CGBitmapInfo.byteOrder32Big.rawValue))
        context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let rgba = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        return SIMD3(Int(rgba[0]), Int(rgba[1]), Int(rgba[2]))
    }

    private func close(_ lhs: SIMD3<Int>, _ rhs: SIMD3<Int>, tolerance: Int) -> Bool {
        (0..<3).allSatisfy { abs(lhs[$0] - rhs[$0]) <= tolerance }
    }
}
