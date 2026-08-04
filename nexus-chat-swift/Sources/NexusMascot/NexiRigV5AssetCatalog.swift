import CoreGraphics
import Foundation
import ImageIO

// MARK: - Runtime files

enum NexiRigV5RuntimeAssetID: String, CaseIterable, Hashable, Sendable {
  case bodyAtlas
  case headAtlas
  case expressionPawAtlas
  case faceDynamicsAtlas
  case neutral
}

enum NexiRigV5AtlasID: String, CaseIterable, Hashable, Sendable {
  case body
  case head
  case expressionPaw
  case faceDynamics
}

struct NexiRigV5PixelSize: Equatable, Hashable, Sendable {
  let width: Int
  let height: Int
}

enum NexiRigV5AssetLayout: Equatable, Hashable, Sendable {
  case atlas(columns: Int, rows: Int)
  case standalone
}

struct NexiRigV5RuntimeAsset: Equatable, Hashable, Sendable {
  let id: NexiRigV5RuntimeAssetID
  let resourceName: String
  let fileExtension: String
  let pixelSize: NexiRigV5PixelSize
  let layout: NexiRigV5AssetLayout
  let atlas: NexiRigV5AtlasID?
  let semanticRole: String

  var fileName: String {
    "\(resourceName).\(fileExtension)"
  }
}

// MARK: - Exact 4 x 4 atlas contract

struct NexiRigV5AtlasCell: Equatable, Hashable, Sendable {
  let atlas: NexiRigV5AtlasID
  let row: Int
  let column: Int

  var identifier: String {
    "\(atlas.rawValue).r\(row)c\(column)"
  }
}

struct NexiRigV5NormalizedRect: Equatable, Hashable, Sendable {
  let x: Double
  let y: Double
  let width: Double
  let height: Double
}

enum NexiRigV5AtlasContentKind: String, Hashable, Sendable {
  case body
  case limb
  case paw
  case tail
  case head
  case ear
  case face
  case eye
  case lid
  case brow
  case mouth
}

/// One physical atlas cell and its single stable semantic identity.
///
/// V5 keeps the composite reference cells in the head sheet named as
/// composites, while the face-dynamics sheet owns the genuinely independent
/// eye-white, iris, lid and brow artwork used by the articulated renderer.
struct NexiRigV5SemanticSlot: Equatable, Hashable, Sendable {
  let cell: NexiRigV5AtlasCell
  let semanticName: String
  let kind: NexiRigV5AtlasContentKind

  var normalizedRect: NexiRigV5NormalizedRect {
    NexiRigV5NormalizedRect(
      x: Double(cell.column) / 4,
      y: Double(cell.row) / 4,
      width: 0.25,
      height: 0.25
    )
  }
}

// MARK: - Production manifest

enum NexiRigV5AssetCatalog {
  static let expectedPixelSize = NexiRigV5PixelSize(
    width: 1_254,
    height: 1_254
  )

  static let runtimeAssets: [NexiRigV5RuntimeAsset] = [
    runtimeAsset(
      .bodyAtlas,
      "NexiV5BodyAtlas",
      atlas: .body,
      role: "atlas.body"
    ),
    runtimeAsset(
      .headAtlas,
      "NexiV5HeadAtlas",
      atlas: .head,
      role: "atlas.head"
    ),
    runtimeAsset(
      .expressionPawAtlas,
      "NexiV5ExpressionPawAtlas",
      atlas: .expressionPaw,
      role: "atlas.expressionPaw"
    ),
    runtimeAsset(
      .faceDynamicsAtlas,
      "NexiV5FaceDynamicsAtlas",
      atlas: .faceDynamics,
      role: "atlas.faceDynamics"
    ),
    NexiRigV5RuntimeAsset(
      id: .neutral,
      resourceName: "NexiV5Neutral",
      fileExtension: "png",
      pixelSize: expectedPixelSize,
      layout: .standalone,
      atlas: nil,
      semanticRole: "character.neutralFallback"
    ),
  ]

  /// Every physical cell is written explicitly so art regeneration cannot
  /// silently reorder a sheet while structural tests continue to pass.
  static let semanticSlots: [NexiRigV5SemanticSlot] = [
    // Body atlas.
    slot(.body, 0, 0, "body.pelvisAndUpperLegs", .body),
    slot(.body, 0, 1, "body.torsoBellyChest", .body),
    slot(.body, 0, 2, "arm.left.upper", .limb),
    slot(.body, 0, 3, "arm.right.upper", .limb),
    slot(.body, 1, 0, "arm.left.forearm", .limb),
    slot(.body, 1, 1, "arm.right.forearm", .limb),
    slot(.body, 1, 2, "paw.left.relaxed", .paw),
    slot(.body, 1, 3, "paw.right.relaxed", .paw),
    slot(.body, 2, 0, "leg.left.shin", .limb),
    slot(.body, 2, 1, "leg.right.shin", .limb),
    slot(.body, 2, 2, "leg.left.lowerFoot", .limb),
    slot(.body, 2, 3, "leg.right.lowerFoot", .limb),
    slot(.body, 3, 0, "foot.left", .limb),
    slot(.body, 3, 1, "foot.right", .limb),
    slot(.body, 3, 2, "tail.baseMid", .tail),
    slot(.body, 3, 3, "tail.tipAccent", .tail),

    // Head atlas. Composite cells remain explicit reference artwork.
    slot(.head, 0, 0, "face.headBase", .head),
    slot(.head, 0, 1, "ear.left.outer", .ear),
    slot(.head, 0, 2, "ear.right.outer", .ear),
    slot(.head, 0, 3, "head.hairTuft", .head),
    slot(.head, 1, 0, "ear.left.inner", .ear),
    slot(.head, 1, 1, "ear.right.inner", .ear),
    slot(.head, 1, 2, "eye.left.compositeReference", .eye),
    slot(.head, 1, 3, "eye.right.compositeReference", .eye),
    slot(.head, 2, 0, "lid.left.compositeReference", .lid),
    slot(.head, 2, 1, "lid.right.compositeReference", .lid),
    slot(.head, 2, 2, "brow.left.baseReference", .brow),
    slot(.head, 2, 3, "brow.right.baseReference", .brow),
    slot(.head, 3, 0, "face.nose", .face),
    slot(.head, 3, 1, "face.muzzle", .face),
    slot(.head, 3, 2, "face.cheek.left", .face),
    slot(.head, 3, 3, "face.cheek.right", .face),

    // Expression and paw atlas. Mouth cells contain no duplicate muzzle.
    slot(.expressionPaw, 0, 0, "mouth.closedNeutral", .mouth),
    slot(.expressionPaw, 0, 1, "mouth.softSmile", .mouth),
    slot(.expressionPaw, 0, 2, "mouth.openSmile", .mouth),
    slot(.expressionPaw, 0, 3, "mouth.toothyGrin", .mouth),
    slot(.expressionPaw, 1, 0, "mouth.laugh", .mouth),
    slot(.expressionPaw, 1, 1, "mouth.surpriseO", .mouth),
    slot(.expressionPaw, 1, 2, "mouth.ponderingPout", .mouth),
    slot(.expressionPaw, 1, 3, "mouth.yawn", .mouth),
    slot(.expressionPaw, 2, 0, "paw.left.openWave", .paw),
    slot(.expressionPaw, 2, 1, "paw.right.openWave", .paw),
    slot(.expressionPaw, 2, 2, "paw.left.grip", .paw),
    slot(.expressionPaw, 2, 3, "paw.right.grip", .paw),
    slot(.expressionPaw, 3, 0, "paw.left.point", .paw),
    slot(.expressionPaw, 3, 1, "paw.left.thumbsUp", .paw),
    slot(.expressionPaw, 3, 2, "paw.supportingPair", .paw),
    slot(.expressionPaw, 3, 3, "paw.right.point", .paw),

    // Independent face dynamics atlas.
    slot(.faceDynamics, 0, 0, "eye.left.white", .eye),
    slot(.faceDynamics, 0, 1, "eye.right.white", .eye),
    slot(
      .faceDynamics, 0, 2,
      "eye.left.irisPupilHighlight", .eye
    ),
    slot(
      .faceDynamics, 0, 3,
      "eye.right.irisPupilHighlight", .eye
    ),
    slot(.faceDynamics, 1, 0, "lid.left.upper", .lid),
    slot(.faceDynamics, 1, 1, "lid.right.upper", .lid),
    slot(.faceDynamics, 1, 2, "lid.left.lower", .lid),
    slot(.faceDynamics, 1, 3, "lid.right.lower", .lid),
    slot(.faceDynamics, 2, 0, "eye.left.closed", .lid),
    slot(.faceDynamics, 2, 1, "eye.right.closed", .lid),
    slot(.faceDynamics, 2, 2, "eye.left.happySquint", .eye),
    slot(.faceDynamics, 2, 3, "eye.right.happySquint", .eye),
    slot(.faceDynamics, 3, 0, "brow.left.neutral", .brow),
    slot(.faceDynamics, 3, 1, "brow.right.neutral", .brow),
    slot(.faceDynamics, 3, 2, "brow.left.raised", .brow),
    slot(.faceDynamics, 3, 3, "brow.right.raised", .brow),
  ]

  static var runtimePNGNames: [String] {
    runtimeAssets.map(\.fileName)
  }

  static var semanticSlotNames: Set<String> {
    Set(semanticSlots.map(\.semanticName))
  }

  static func runtimeAsset(
    _ id: NexiRigV5RuntimeAssetID
  ) -> NexiRigV5RuntimeAsset? {
    runtimeAssets.first { $0.id == id }
  }

  static func semanticSlot(
    at cell: NexiRigV5AtlasCell
  ) -> NexiRigV5SemanticSlot? {
    semanticSlots.first { $0.cell == cell }
  }

  static func semanticSlot(
    named semanticName: String
  ) -> NexiRigV5SemanticSlot? {
    semanticSlots.first { $0.semanticName == semanticName }
  }

  static func resourceURL(
    for id: NexiRigV5RuntimeAssetID
  ) -> URL? {
    guard let asset = runtimeAsset(id) else { return nil }
    return Bundle.module.url(
      forResource: asset.resourceName,
      withExtension: asset.fileExtension,
      subdirectory: "RigV5"
    )
      ?? Bundle.module.url(
        forResource: asset.resourceName,
        withExtension: asset.fileExtension
      )
  }

  /// Pure manifest errors; no files are decoded by this validation.
  static var validationIssues: [String] {
    runtimeAssetValidationIssues + atlasValidationIssues
  }

  /// Bundle-level validation verifies the authored files rather than trusting
  /// filename declarations: 1254 square, 8-bit RGBA, transparent corners and
  /// visible artwork in every declared atlas cell.
  static var resourceValidationIssues: [String] {
    runtimeAssets.flatMap(validateResource)
  }

  private static var runtimeAssetValidationIssues: [String] {
    var issues: [String] = []
    let expectedFiles: Set<String> = [
      "NexiV5BodyAtlas.png",
      "NexiV5HeadAtlas.png",
      "NexiV5ExpressionPawAtlas.png",
      "NexiV5FaceDynamicsAtlas.png",
      "NexiV5Neutral.png",
    ]

    if runtimeAssets.count != 5
      || Set(runtimeAssets.map(\.id)).count != runtimeAssets.count
    {
      issues.append("V5 runtime manifest must contain five unique assets")
    }
    if Set(runtimePNGNames) != expectedFiles {
      issues.append("V5 runtime PNG names do not match the authored pack")
    }
    if runtimeAssets.contains(where: {
      $0.fileExtension != "png" || $0.pixelSize != expectedPixelSize
        || $0.semanticRole.isEmpty
    }) {
      issues.append("Every V5 runtime asset must declare PNG, 1254 x 1254 and a role")
    }
    if Set(runtimeAssets.map(\.semanticRole)).count != runtimeAssets.count {
      issues.append("V5 runtime semantic roles must be unique")
    }

    let atlases = runtimeAssets.filter { $0.atlas != nil }
    if Set(atlases.compactMap(\.atlas)) != Set(NexiRigV5AtlasID.allCases) {
      issues.append("Every V5 atlas identifier must have one runtime PNG")
    }
    if atlases.contains(where: { asset in
      guard case .atlas(columns: 4, rows: 4) = asset.layout else {
        return true
      }
      return false
    }) {
      issues.append("Every V5 atlas must declare a 4 x 4 grid")
    }
    if runtimeAsset(.neutral)?.layout != .standalone
      || runtimeAsset(.neutral)?.atlas != nil
      || runtimeAsset(.neutral)?.semanticRole
        != "character.neutralFallback"
    {
      issues.append("NexiV5Neutral must be the standalone semantic fallback")
    }
    return issues
  }

  private static var atlasValidationIssues: [String] {
    var issues: [String] = []
    let expectedCoordinates = Set(
      (0..<4).flatMap { row in
        (0..<4).map { column in "\(row):\(column)" }
      }
    )

    if semanticSlots.count != NexiRigV5AtlasID.allCases.count * 16 {
      issues.append("V5 manifest must describe all 64 atlas cells")
    }
    if Set(semanticSlots.map(\.cell)).count != semanticSlots.count {
      issues.append("V5 atlas coordinates must be unique")
    }
    if semanticSlotNames.count != semanticSlots.count {
      issues.append("V5 semantic slot names must be unique")
    }

    for atlas in NexiRigV5AtlasID.allCases {
      let slots = semanticSlots.filter { $0.cell.atlas == atlas }
      let actualCoordinates = Set(
        slots.map { "\($0.cell.row):\($0.cell.column)" }
      )
      if slots.count != 16 || actualCoordinates != expectedCoordinates {
        issues.append("\(atlas.rawValue) must define every 4 x 4 cell")
      }
    }

    if semanticSlots.contains(where: { slot in
      let rect = slot.normalizedRect
      return slot.semanticName.isEmpty
        || !(0..<4).contains(slot.cell.row)
        || !(0..<4).contains(slot.cell.column)
        || rect.x < 0 || rect.y < 0
        || rect.width != 0.25 || rect.height != 0.25
        || rect.x + rect.width > 1
        || rect.y + rect.height > 1
    }) {
      issues.append("V5 atlas slots must use valid semantic names and crops")
    }
    return issues
  }

  private static func validateResource(
    _ asset: NexiRigV5RuntimeAsset
  ) -> [String] {
    guard let url = resourceURL(for: asset.id) else {
      return ["Missing bundled V5 resource: \(asset.fileName)"]
    }
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else {
      return ["Cannot decode bundled V5 resource: \(asset.fileName)"]
    }

    var issues: [String] = []
    if image.width != expectedPixelSize.width
      || image.height != expectedPixelSize.height
    {
      issues.append("\(asset.fileName) must be exactly 1254 x 1254")
    }
    if image.bitsPerComponent != 8 || image.bitsPerPixel != 32
      || image.colorSpace?.model != .rgb || !hasAlpha(image)
    {
      issues.append("\(asset.fileName) must decode as 8-bit RGBA")
    }

    guard let bytes = rgbaBytes(for: image) else {
      issues.append("Cannot inspect RGBA pixels in \(asset.fileName)")
      return issues
    }
    let corners = [
      (0, 0),
      (image.width - 1, 0),
      (0, image.height - 1),
      (image.width - 1, image.height - 1),
    ]
    if corners.contains(where: { point in
      alphaValue(
        x: point.0,
        y: point.1,
        width: image.width,
        bytes: bytes
      ) >= 8
    }) {
      issues.append("\(asset.fileName) must have transparent corners")
    }

    if let atlas = asset.atlas {
      for row in 0..<4 {
        for column in 0..<4
        where !cellContainsVisibleAlpha(
          row: row,
          column: column,
          width: image.width,
          height: image.height,
          bytes: bytes
        ) {
          issues.append("\(atlas.rawValue).r\(row)c\(column) is visually empty")
        }
      }
    } else if !stride(from: 3, to: bytes.count, by: 4).contains(where: {
      bytes[$0] >= 8
    }) {
      issues.append("\(asset.fileName) contains no visible artwork")
    }
    return issues
  }

  private static func hasAlpha(_ image: CGImage) -> Bool {
    switch image.alphaInfo {
    case .none, .noneSkipFirst, .noneSkipLast:
      false
    default:
      true
    }
  }

  private static func rgbaBytes(for image: CGImage) -> [UInt8]? {
    var bytes = [UInt8](
      repeating: 0,
      count: image.width * image.height * 4
    )
    let didDraw = bytes.withUnsafeMutableBytes { storage -> Bool in
      guard
        let context = CGContext(
          data: storage.baseAddress,
          width: image.width,
          height: image.height,
          bitsPerComponent: 8,
          bytesPerRow: image.width * 4,
          space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
      else {
        return false
      }
      context.interpolationQuality = .none
      context.draw(
        image,
        in: CGRect(x: 0, y: 0, width: image.width, height: image.height)
      )
      return true
    }
    return didDraw ? bytes : nil
  }

  private static func alphaValue(
    x: Int,
    y: Int,
    width: Int,
    bytes: [UInt8]
  ) -> UInt8 {
    bytes[(y * width + x) * 4 + 3]
  }

  private static func cellContainsVisibleAlpha(
    row: Int,
    column: Int,
    width: Int,
    height: Int,
    bytes: [UInt8]
  ) -> Bool {
    let minX = column * width / 4
    let maxX = (column + 1) * width / 4
    let minY = row * height / 4
    let maxY = (row + 1) * height / 4

    for y in minY..<maxY {
      for x in minX..<maxX
      where alphaValue(x: x, y: y, width: width, bytes: bytes) >= 8 {
        return true
      }
    }
    return false
  }

  private static func runtimeAsset(
    _ id: NexiRigV5RuntimeAssetID,
    _ resourceName: String,
    atlas: NexiRigV5AtlasID,
    role: String
  ) -> NexiRigV5RuntimeAsset {
    NexiRigV5RuntimeAsset(
      id: id,
      resourceName: resourceName,
      fileExtension: "png",
      pixelSize: expectedPixelSize,
      layout: .atlas(columns: 4, rows: 4),
      atlas: atlas,
      semanticRole: role
    )
  }

  private static func slot(
    _ atlas: NexiRigV5AtlasID,
    _ row: Int,
    _ column: Int,
    _ semanticName: String,
    _ kind: NexiRigV5AtlasContentKind
  ) -> NexiRigV5SemanticSlot {
    NexiRigV5SemanticSlot(
      cell: NexiRigV5AtlasCell(
        atlas: atlas,
        row: row,
        column: column
      ),
      semanticName: semanticName,
      kind: kind
    )
  }
}
