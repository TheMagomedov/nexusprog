import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import NexusMascot

@Suite("Nexi V4 production asset catalog")
struct NexiRigV4AssetCatalogTests {
    @Test("Manifest declares the five exact 1254px runtime PNGs")
    func runtimeManifest() {
        let assets = NexiRigV4AssetCatalog.runtimeAssets

        #expect(assets.count == 5)
        #expect(Set(assets.map(\.id)).count == assets.count)
        #expect(Set(NexiRigV4AssetCatalog.runtimePNGNames) == [
            "NexiV4BodyAtlas.png",
            "NexiV4HeadAtlas.png",
            "NexiV4ExpressionPawAtlas.png",
            "NexiV4PropFXAtlas.png",
            "NexiV4Neutral.png",
        ])
        #expect(assets.allSatisfy {
            $0.pixelSize == NexiRigV4PixelSize(
                width: 1_254,
                height: 1_254
            )
        })
        #expect(NexiRigV4AssetCatalog.validationIssues.isEmpty)
    }

    @Test("Every runtime PNG is bundled RGBA with transparent corners")
    func runtimeImagesAreValid() throws {
        #expect(NexiRigV4AssetCatalog.resourceValidationIssues.isEmpty)

        for asset in NexiRigV4AssetCatalog.runtimeAssets {
            let url = try #require(
                NexiRigV4AssetCatalog.resourceURL(for: asset.id)
            )
            let source = try #require(
                CGImageSourceCreateWithURL(url as CFURL, nil)
            )
            let image = try #require(
                CGImageSourceCreateImageAtIndex(source, 0, nil)
            )

            #expect(image.width == 1_254, "Unexpected width: \(asset.fileName)")
            #expect(image.height == 1_254, "Unexpected height: \(asset.fileName)")
            #expect(hasAlpha(image), "Missing alpha: \(asset.fileName)")

            let corners = [
                CGPoint(x: 0, y: 0),
                CGPoint(x: CGFloat(image.width - 1), y: 0),
                CGPoint(x: 0, y: CGFloat(image.height - 1)),
                CGPoint(
                    x: CGFloat(image.width - 1),
                    y: CGFloat(image.height - 1)
                ),
            ]
            for corner in corners {
                let cornerAlpha = try #require(
                    alphaValue(at: corner, in: image)
                )
                #expect(
                    cornerAlpha < 8,
                    "Opaque corner in \(asset.fileName) at \(corner)"
                )
            }
        }
    }

    @Test("Each authored atlas defines every unique cell in its 4x4 grid")
    func atlasGridIsCompleteAndUnique() {
        let slots = NexiRigV4AssetCatalog.atlasSlots

        #expect(slots.count == 64)
        #expect(Set(slots.map(\.cell)).count == slots.count)
        #expect(Set(slots.map(\.contentName)).count == slots.count)

        for atlas in NexiRigV4AtlasID.allCases {
            let atlasSlots = slots.filter { $0.cell.atlas == atlas }
            #expect(atlasSlots.count == 16)
            #expect(Set(atlasSlots.map(\.cell.row)) == Set(0..<4))
            #expect(Set(atlasSlots.map(\.cell.column)) == Set(0..<4))
            #expect(atlasSlots.allSatisfy {
                $0.normalizedRect.width == 0.25
                    && $0.normalizedRect.height == 0.25
            })
        }
    }

    @Test("Semantic mapping exactly covers unique NexiRigV4 asset slots")
    func semanticMappingMatchesRig() {
        let mappings = NexiRigV4AssetCatalog.rigSlotMappings
        let mappedNames = mappings.map(\.assetSlot)

        #expect(Set(mappedNames).count == mappedNames.count)
        #expect(
            Set(mappedNames)
                == NexiRigV4AssetCatalog.expectedRigAssetSlots
        )
        #expect(mappings.allSatisfy { mapping in
            switch mapping.source {
            case let .atlas(cell, _):
                return NexiRigV4AssetCatalog.atlasSlot(at: cell) != nil
            case let .procedural(identifier):
                return !identifier.isEmpty
            }
        })
        #expect(
            NexiRigV4AssetCatalog.mapping(for: "shadow.contact")?.source
                == .procedural(identifier: "contactShadow.ellipse")
        )
    }

    private func hasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            return false
        default:
            return true
        }
    }

    private func alphaValue(
        at point: CGPoint,
        in image: CGImage
    ) -> UInt8? {
        guard let pixelImage = image.cropping(
            to: CGRect(x: point.x, y: point.y, width: 1, height: 1)
        ) else {
            return nil
        }

        var pixel = [UInt8](repeating: 0, count: 4)
        let didDraw = pixel.withUnsafeMutableBytes { storage -> Bool in
            guard let context = CGContext(
                data: storage.baseAddress,
                width: 1,
                height: 1,
                bitsPerComponent: 8,
                bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                return false
            }
            context.interpolationQuality = .none
            context.draw(
                pixelImage,
                in: CGRect(x: 0, y: 0, width: 1, height: 1)
            )
            return true
        }
        return didDraw ? pixel[3] : nil
    }
}
