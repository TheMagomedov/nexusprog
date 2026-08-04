import CoreGraphics
import Foundation
import ImageIO
import Testing

@testable import NexusMascot

@Suite("Nexi V5 production asset catalog")
struct NexiRigV5AssetCatalogTests {
  @Test("Manifest declares the five exact 1254px RGBA assets")
  func runtimeManifest() {
    let assets = NexiRigV5AssetCatalog.runtimeAssets

    #expect(assets.count == 5)
    #expect(Set(assets.map(\.id)).count == assets.count)
    #expect(
      Set(NexiRigV5AssetCatalog.runtimePNGNames) == [
        "NexiV5BodyAtlas.png",
        "NexiV5HeadAtlas.png",
        "NexiV5ExpressionPawAtlas.png",
        "NexiV5FaceDynamicsAtlas.png",
        "NexiV5Neutral.png",
      ])
    #expect(
      assets.allSatisfy {
        $0.pixelSize == NexiRigV5PixelSize(width: 1_254, height: 1_254)
          && $0.fileExtension == "png"
          && !$0.semanticRole.isEmpty
      })
    #expect(
      NexiRigV5AssetCatalog.runtimeAsset(.neutral)?.layout == .standalone
    )
    #expect(
      NexiRigV5AssetCatalog.runtimeAsset(.neutral)?.semanticRole
        == "character.neutralFallback"
    )
    #expect(NexiRigV5AssetCatalog.validationIssues.isEmpty)
  }

  @Test("Bundle PNGs are RGBA, transparent and every atlas cell is visible")
  func runtimeImagesAreValid() throws {
    #expect(NexiRigV5AssetCatalog.resourceValidationIssues.isEmpty)

    for asset in NexiRigV5AssetCatalog.runtimeAssets {
      let url = try #require(
        NexiRigV5AssetCatalog.resourceURL(for: asset.id)
      )
      let source = try #require(
        CGImageSourceCreateWithURL(url as CFURL, nil)
      )
      let image = try #require(
        CGImageSourceCreateImageAtIndex(source, 0, nil)
      )

      #expect(image.width == 1_254, "Unexpected width: \(asset.fileName)")
      #expect(image.height == 1_254, "Unexpected height: \(asset.fileName)")
      #expect(image.bitsPerComponent == 8)
      #expect(image.bitsPerPixel == 32)
      #expect(image.colorSpace?.model == .rgb)
      #expect(hasAlpha(image), "Missing alpha: \(asset.fileName)")
    }
  }

  @Test("Four atlases define all 64 unique semantic cells")
  func gridsAreCompleteAndUnique() {
    let slots = NexiRigV5AssetCatalog.semanticSlots

    #expect(slots.count == 64)
    #expect(Set(slots.map(\.cell)).count == 64)
    #expect(Set(slots.map(\.semanticName)).count == 64)
    #expect(NexiRigV5AssetCatalog.semanticSlotNames.count == 64)

    for atlas in NexiRigV5AtlasID.allCases {
      let atlasSlots = slots.filter { $0.cell.atlas == atlas }
      let coordinates = Set(
        atlasSlots.map { "\($0.cell.row):\($0.cell.column)" }
      )
      let expected = Set(
        (0..<4).flatMap { row in
          (0..<4).map { column in "\(row):\(column)" }
        }
      )

      #expect(atlasSlots.count == 16)
      #expect(coordinates == expected)
      #expect(
        atlasSlots.allSatisfy {
          $0.normalizedRect.width == 0.25
            && $0.normalizedRect.height == 0.25
            && $0.normalizedRect.x >= 0
            && $0.normalizedRect.y >= 0
            && $0.normalizedRect.x + $0.normalizedRect.width <= 1
            && $0.normalizedRect.y + $0.normalizedRect.height <= 1
        })
    }
  }

  @Test("V5 semantics expose independent face dynamics and articulated art")
  func keySemanticSlots() throws {
    let cases: [(String, NexiRigV5AtlasID, Int, Int, NexiRigV5AtlasContentKind)] = [
      ("tail.tipAccent", .body, 3, 3, .tail),
      ("face.headBase", .head, 0, 0, .head),
      ("mouth.yawn", .expressionPaw, 1, 3, .mouth),
      ("paw.supportingPair", .expressionPaw, 3, 2, .paw),
      ("eye.left.white", .faceDynamics, 0, 0, .eye),
      ("eye.left.irisPupilHighlight", .faceDynamics, 0, 2, .eye),
      ("lid.right.lower", .faceDynamics, 1, 3, .lid),
      ("eye.left.closed", .faceDynamics, 2, 0, .lid),
      ("eye.right.happySquint", .faceDynamics, 2, 3, .eye),
      ("brow.left.neutral", .faceDynamics, 3, 0, .brow),
      ("brow.right.raised", .faceDynamics, 3, 3, .brow),
    ]

    for item in cases {
      let slot = try #require(
        NexiRigV5AssetCatalog.semanticSlot(named: item.0)
      )
      #expect(
        slot.cell
          == NexiRigV5AtlasCell(
            atlas: item.1,
            row: item.2,
            column: item.3
          ))
      #expect(
        NexiRigV5AssetCatalog.semanticSlot(at: slot.cell) == slot
      )
      #expect(slot.kind == item.4)
    }

    #expect(
      NexiRigV5AssetCatalog.semanticSlot(named: "eye.left.white")?.cell
        != NexiRigV5AssetCatalog.semanticSlot(
          named: "eye.left.irisPupilHighlight"
        )?.cell
    )
  }

  private func hasAlpha(_ image: CGImage) -> Bool {
    switch image.alphaInfo {
    case .none, .noneSkipFirst, .noneSkipLast:
      false
    default:
      true
    }
  }
}
