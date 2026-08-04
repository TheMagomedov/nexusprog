import Foundation

// MARK: - Runtime files

enum NexiRigV4RuntimeAssetID: String, CaseIterable, Hashable, Sendable {
    case bodyAtlas
    case headAtlas
    case expressionPawAtlas
    case propFXAtlas
    case neutral
}

enum NexiRigV4AtlasID: String, CaseIterable, Hashable, Sendable {
    case body
    case head
    case expressionPaw
    case propFX
}

struct NexiRigV4PixelSize: Equatable, Hashable, Sendable {
    let width: Int
    let height: Int
}

enum NexiRigV4AssetLayout: Equatable, Hashable, Sendable {
    case atlas(columns: Int, rows: Int)
    case standalone
}

struct NexiRigV4RuntimeAsset: Equatable, Hashable, Sendable {
    let id: NexiRigV4RuntimeAssetID
    let resourceName: String
    let fileExtension: String
    let pixelSize: NexiRigV4PixelSize
    let layout: NexiRigV4AssetLayout
    let atlas: NexiRigV4AtlasID?

    var fileName: String {
        "\(resourceName).\(fileExtension)"
    }
}

// MARK: - Atlas contract

struct NexiRigV4AtlasCell: Equatable, Hashable, Sendable {
    let atlas: NexiRigV4AtlasID
    let row: Int
    let column: Int

    var identifier: String {
        "\(atlas.rawValue).r\(row)c\(column)"
    }
}

struct NexiRigV4NormalizedRect: Equatable, Hashable, Sendable {
    let x: Double
    let y: Double
    let width: Double
    let height: Double
}

enum NexiRigV4AtlasContentKind: String, Hashable, Sendable {
    case body
    case head
    case expression
    case paw
    case prop
    case effect
}

struct NexiRigV4AtlasSlot: Equatable, Hashable, Sendable {
    let cell: NexiRigV4AtlasCell
    /// Stable description of the artwork occupying the physical cell.
    let contentName: String
    let kind: NexiRigV4AtlasContentKind

    /// Top-left-origin normalized crop suitable for `CALayer.contentsRect`.
    var normalizedRect: NexiRigV4NormalizedRect {
        NexiRigV4NormalizedRect(
            x: Double(cell.column) / 4,
            y: Double(cell.row) / 4,
            width: 0.25,
            height: 0.25
        )
    }
}

enum NexiRigV4SemanticAssetSource: Equatable, Hashable, Sendable {
    case atlas(
        cell: NexiRigV4AtlasCell,
        mirroredHorizontally: Bool
    )
    case procedural(identifier: String)
}

struct NexiRigV4SemanticAssetMapping: Equatable, Hashable, Sendable {
    /// Exact logical name consumed by `NexiRigV4`.
    let assetSlot: String
    let source: NexiRigV4SemanticAssetSource
}

// MARK: - Production manifest

/// Renderer-independent contract for the authored V4 PNG package.
///
/// The atlases currently contain composite artwork in a few cells. Multiple
/// articulated rig slots may therefore resolve to the same cell; semantic slot
/// names remain unique while physical atlas coordinates remain deterministic.
enum NexiRigV4AssetCatalog {
    static let expectedPixelSize = NexiRigV4PixelSize(
        width: 1_254,
        height: 1_254
    )

    static let runtimeAssets: [NexiRigV4RuntimeAsset] = [
        runtimeAsset(
            .bodyAtlas,
            "NexiV4BodyAtlas",
            atlas: .body
        ),
        runtimeAsset(
            .headAtlas,
            "NexiV4HeadAtlas",
            atlas: .head
        ),
        runtimeAsset(
            .expressionPawAtlas,
            "NexiV4ExpressionPawAtlas",
            atlas: .expressionPaw
        ),
        runtimeAsset(
            .propFXAtlas,
            "NexiV4PropFXAtlas",
            atlas: .propFX
        ),
        NexiRigV4RuntimeAsset(
            id: .neutral,
            resourceName: "NexiV4Neutral",
            fileExtension: "png",
            pixelSize: expectedPixelSize,
            layout: .standalone,
            atlas: nil
        ),
    ]

    static let atlasSlots: [NexiRigV4AtlasSlot] = [
        // Body atlas: complete 4 x 4 authored grid.
        slot(.body, 0, 0, "body.pelvisAndUpperLegs", .body),
        slot(.body, 0, 1, "body.torsoBellyChest", .body),
        slot(.body, 0, 2, "arm.left.upper", .body),
        slot(.body, 0, 3, "arm.right.upper", .body),
        slot(.body, 1, 0, "arm.left.forearm", .body),
        slot(.body, 1, 1, "arm.right.forearm", .body),
        slot(.body, 1, 2, "paw.left.relaxed", .paw),
        slot(.body, 1, 3, "paw.right.relaxed", .paw),
        slot(.body, 2, 0, "leg.left.shin", .body),
        slot(.body, 2, 1, "leg.right.shin", .body),
        slot(.body, 2, 2, "leg.left.lowerFoot", .body),
        slot(.body, 2, 3, "leg.right.lowerFoot", .body),
        slot(.body, 3, 0, "foot.left", .body),
        slot(.body, 3, 1, "foot.right", .body),
        slot(.body, 3, 2, "tail.baseMid", .body),
        slot(.body, 3, 3, "tail.tipAccent", .body),

        // Head atlas: base, ears, eyes, lids, brows and muzzle details.
        slot(.head, 0, 0, "face.headBase", .head),
        slot(.head, 0, 1, "ear.left.outer", .head),
        slot(.head, 0, 2, "ear.right.outer", .head),
        slot(.head, 0, 3, "head.hairTuft", .head),
        slot(.head, 1, 0, "ear.left.inner", .head),
        slot(.head, 1, 1, "ear.right.inner", .head),
        slot(.head, 1, 2, "eye.left.composite", .head),
        slot(.head, 1, 3, "eye.right.composite", .head),
        slot(.head, 2, 0, "eye.left.lids", .head),
        slot(.head, 2, 1, "eye.right.lids", .head),
        slot(.head, 2, 2, "brow.left", .head),
        slot(.head, 2, 3, "brow.right", .head),
        slot(.head, 3, 0, "face.nose", .head),
        slot(.head, 3, 1, "face.muzzle", .head),
        slot(.head, 3, 2, "face.cheek.left", .head),
        slot(.head, 3, 3, "face.cheek.right", .head),

        // Expression/paw atlas: eight expressions and eight paw poses.
        slot(
            .expressionPaw, 0, 0,
            "mouth.closedNeutral", .expression
        ),
        slot(
            .expressionPaw, 0, 1,
            "mouth.softSmile", .expression
        ),
        slot(
            .expressionPaw, 0, 2,
            "mouth.closedSmile", .expression
        ),
        slot(
            .expressionPaw, 0, 3,
            "mouth.openSmile", .expression
        ),
        slot(.expressionPaw, 1, 0, "mouth.grin", .expression),
        slot(.expressionPaw, 1, 1, "mouth.surpriseO", .expression),
        slot(
            .expressionPaw, 1, 2,
            "mouth.ponderingPout", .expression
        ),
        slot(
            .expressionPaw, 1, 3,
            "mouth.yawnPhonemes", .expression
        ),
        slot(.expressionPaw, 2, 0, "paw.left.openWave", .paw),
        slot(.expressionPaw, 2, 1, "paw.right.openWave", .paw),
        slot(.expressionPaw, 2, 2, "paw.left.grips", .paw),
        slot(.expressionPaw, 2, 3, "paw.right.grips", .paw),
        slot(.expressionPaw, 3, 0, "paw.left.point", .paw),
        slot(.expressionPaw, 3, 1, "paw.left.thumbUpFist", .paw),
        slot(.expressionPaw, 3, 2, "paw.supportingPair", .paw),
        slot(
            .expressionPaw, 3, 3,
            "paw.right.pointThumbUpFist", .paw
        ),

        // Prop/FX atlas: props first, reusable secondary effects last.
        slot(.propFX, 0, 0, "prop.paperPlane", .prop),
        slot(.propFX, 0, 1, "prop.phone", .prop),
        slot(.propFX, 0, 2, "prop.magnifier", .prop),
        slot(.propFX, 0, 3, "prop.note", .prop),
        slot(.propFX, 1, 0, "prop.archiveBox", .prop),
        slot(.propFX, 1, 1, "prop.map", .prop),
        slot(.propFX, 1, 2, "prop.telescope", .prop),
        slot(.propFX, 1, 3, "prop.photo", .prop),
        slot(.propFX, 2, 0, "prop.wateringCan", .prop),
        slot(.propFX, 2, 1, "prop.communityBadge", .prop),
        slot(.propFX, 2, 2, "fx.chatBubbles", .effect),
        slot(.propFX, 2, 3, "fx.sparkle", .effect),
        slot(.propFX, 3, 0, "fx.flightPath", .effect),
        slot(.propFX, 3, 1, "fx.footprints", .effect),
        slot(.propFX, 3, 2, "fx.idea", .effect),
        slot(.propFX, 3, 3, "fx.nexusNetwork", .effect),
    ]

    /// Exact resolution of every unique asset slot declared by the V4 rig.
    static let rigSlotMappings: [NexiRigV4SemanticAssetMapping] = [
        procedural("shadow.contact", "contactShadow.ellipse"),

        map("tail.base", .body, 3, 2),
        map("body.torso", .body, 0, 1),
        map("leg.left.upper", .body, 0, 0),
        map("leg.right.upper", .body, 0, 0),
        map("body.bellyPatch", .body, 0, 1),
        map("body.chestFur", .body, 0, 1),
        map("arm.left.upper", .body, 0, 2),
        map("arm.right.upper", .body, 0, 3),

        map("ear.left.outer", .head, 0, 1),
        map("ear.right.outer", .head, 0, 2),
        map("face.headBase", .head, 0, 0),
        map("face.cheek.left", .head, 3, 2),
        map("face.cheek.right", .head, 3, 3),
        map("face.muzzle", .head, 3, 1),
        map("eye.left.white", .head, 1, 2),
        map("eye.right.white", .head, 1, 3),
        map("eye.left.lid.upper", .head, 2, 0),
        map("eye.right.lid.upper", .head, 2, 1),
        map("eye.left.lid.lower", .head, 2, 0),
        map("eye.right.lid.lower", .head, 2, 1),
        map("brow.left", .head, 2, 2),
        map("brow.right", .head, 2, 3),
        map("head.hairTuft", .head, 0, 3),
        map("face.nose", .head, 3, 0),
        map("mouth.lowerJaw", .expressionPaw, 0, 3),
        map("mouth.tongue", .expressionPaw, 1, 3),
        map("eye.left.iris", .head, 1, 2),
        map("eye.left.pupil", .head, 1, 2),
        map("eye.left.highlight", .head, 1, 2),
        map("eye.right.iris", .head, 1, 3),
        map("eye.right.pupil", .head, 1, 3),
        map("eye.right.highlight", .head, 1, 3),
        map("ear.left.inner", .head, 1, 0),
        map("ear.right.inner", .head, 1, 1),

        map("arm.left.forearm", .body, 1, 0),
        map("paw.left.relaxed", .body, 1, 2),
        map("arm.right.forearm", .body, 1, 1),
        map("paw.right.relaxed", .body, 1, 3),
        map("leg.left.shin", .body, 2, 0),
        map("foot.left", .body, 3, 0),
        map("leg.right.shin", .body, 2, 1),
        map("foot.right", .body, 3, 1),
        map("tail.mid", .body, 3, 2),
        map("tail.tip", .body, 3, 3),
        map("tail.tip.accent", .body, 3, 3),

        map("mouth.closedNeutral", .expressionPaw, 0, 0),
        map("mouth.softSmile", .expressionPaw, 0, 1),
        map("mouth.closedSmile", .expressionPaw, 0, 2),
        map("mouth.openSmile", .expressionPaw, 0, 3),
        map("mouth.grin", .expressionPaw, 1, 0),
        map("mouth.surpriseO", .expressionPaw, 1, 1),
        map("mouth.pondering", .expressionPaw, 1, 2),
        map("mouth.pout", .expressionPaw, 1, 2),
        map("mouth.yawn", .expressionPaw, 1, 3),
        map("mouth.phonemeA", .expressionPaw, 0, 3),
        map("mouth.phonemeE", .expressionPaw, 1, 0),
        map("mouth.phonemeO", .expressionPaw, 1, 1),

        map("paw.left.open", .expressionPaw, 2, 0),
        map("paw.right.open", .expressionPaw, 2, 1),
        map("paw.left.wave", .expressionPaw, 2, 0),
        map("paw.right.wave", .expressionPaw, 2, 1),
        map("paw.left.point", .expressionPaw, 3, 0),
        map("paw.right.point", .expressionPaw, 3, 3),
        map("paw.left.gripSmall", .expressionPaw, 2, 2),
        map("paw.right.gripSmall", .expressionPaw, 2, 3),
        map("paw.left.gripWide", .expressionPaw, 2, 2),
        map("paw.right.gripWide", .expressionPaw, 2, 3),
        map("paw.left.fist", .expressionPaw, 2, 2),
        map("paw.right.fist", .expressionPaw, 2, 3),
        map("paw.left.thumbsUp", .expressionPaw, 3, 1),
        map(
            "paw.right.thumbsUp", .expressionPaw, 3, 1,
            mirroredHorizontally: true
        ),
        map("paw.left.supporting", .expressionPaw, 3, 2),
        map("paw.right.supporting", .expressionPaw, 3, 2),
    ]

    static var runtimePNGNames: [String] {
        runtimeAssets.map(\.fileName)
    }

    static func runtimeAsset(
        _ id: NexiRigV4RuntimeAssetID
    ) -> NexiRigV4RuntimeAsset? {
        runtimeAssets.first { $0.id == id }
    }

    static func atlasSlot(
        at cell: NexiRigV4AtlasCell
    ) -> NexiRigV4AtlasSlot? {
        atlasSlots.first { $0.cell == cell }
    }

    static func mapping(
        for assetSlot: String
    ) -> NexiRigV4SemanticAssetMapping? {
        rigSlotMappings.first { $0.assetSlot == assetSlot }
    }

    static func resourceURL(
        for id: NexiRigV4RuntimeAssetID
    ) -> URL? {
        guard let asset = runtimeAsset(id) else { return nil }

        // SwiftPM may preserve or flatten a processed resource subdirectory,
        // depending on the bundle producer. Support both layouts.
        return Bundle.module.url(
            forResource: asset.resourceName,
            withExtension: asset.fileExtension,
            subdirectory: "RigV4"
        ) ?? Bundle.module.url(
            forResource: asset.resourceName,
            withExtension: asset.fileExtension
        )
    }

    /// Pure manifest errors; safe to assert before any renderer is created.
    static var validationIssues: [String] {
        runtimeAssetValidationIssues
            + atlasValidationIssues
            + semanticMappingValidationIssues
    }

    /// Bundle-level errors kept separate so structural validation is pure.
    static var resourceValidationIssues: [String] {
        runtimeAssets.compactMap { asset in
            resourceURL(for: asset.id) == nil
                ? "Missing bundled V4 resource: \(asset.fileName)"
                : nil
        }
    }

    static var expectedRigAssetSlots: Set<String> {
        var names = Set(
            NexiRigV4.production.nodes.compactMap(\.assetSlot)
        )
        names.formUnion(
            NexiRigV4.production.mouths.map(\.assetSlot)
        )
        for paw in NexiRigV4.production.paws {
            names.insert(paw.leftAssetSlot)
            names.insert(paw.rightAssetSlot)
        }
        return names
    }

    private static var runtimeAssetValidationIssues: [String] {
        var issues: [String] = []
        let expectedFiles: Set<String> = [
            "NexiV4BodyAtlas.png",
            "NexiV4HeadAtlas.png",
            "NexiV4ExpressionPawAtlas.png",
            "NexiV4PropFXAtlas.png",
            "NexiV4Neutral.png",
        ]

        if runtimeAssets.count != 5
            || Set(runtimeAssets.map(\.id)).count != runtimeAssets.count
        {
            issues.append("V4 runtime manifest must contain five unique assets")
        }
        if Set(runtimePNGNames) != expectedFiles {
            issues.append("V4 runtime PNG names do not match the authored pack")
        }
        if runtimeAssets.contains(where: {
            $0.fileExtension != "png" || $0.pixelSize != expectedPixelSize
        }) {
            issues.append("Every V4 runtime PNG must declare 1254 x 1254")
        }

        let atlasAssets = runtimeAssets.filter { $0.atlas != nil }
        if Set(atlasAssets.compactMap(\.atlas))
            != Set(NexiRigV4AtlasID.allCases)
        {
            issues.append("Every V4 atlas identifier must have one runtime PNG")
        }
        if atlasAssets.contains(where: { asset in
            guard case .atlas(columns: 4, rows: 4) = asset.layout else {
                return true
            }
            return false
        }) {
            issues.append("Every V4 atlas must declare a 4 x 4 grid")
        }
        if runtimeAsset(.neutral)?.layout != .standalone
            || runtimeAsset(.neutral)?.atlas != nil
        {
            issues.append("NexiV4Neutral must remain a standalone fallback")
        }

        return issues
    }

    private static var atlasValidationIssues: [String] {
        var issues: [String] = []

        if atlasSlots.count != NexiRigV4AtlasID.allCases.count * 16 {
            issues.append("V4 manifest must describe all 64 atlas cells")
        }
        if Set(atlasSlots.map(\.cell)).count != atlasSlots.count {
            issues.append("V4 atlas coordinates must be unique")
        }
        if Set(atlasSlots.map(\.contentName)).count != atlasSlots.count {
            issues.append("V4 atlas content names must be unique")
        }

        for atlas in NexiRigV4AtlasID.allCases {
            let actual = Set(
                atlasSlots
                    .filter { $0.cell.atlas == atlas }
                    .map { "\($0.cell.row):\($0.cell.column)" }
            )
            let expected = Set(
                (0..<4).flatMap { row in
                    (0..<4).map { column in "\(row):\(column)" }
                }
            )
            if actual != expected {
                issues.append("\(atlas.rawValue) must define every 4 x 4 cell")
            }
        }

        if atlasSlots.contains(where: { slot in
            let rect = slot.normalizedRect
            return !(0..<4).contains(slot.cell.row)
                || !(0..<4).contains(slot.cell.column)
                || rect.x < 0 || rect.y < 0
                || rect.x + rect.width > 1
                || rect.y + rect.height > 1
        }) {
            issues.append("V4 atlas slots must use valid normalized crops")
        }

        return issues
    }

    private static var semanticMappingValidationIssues: [String] {
        var issues: [String] = []
        let names = rigSlotMappings.map(\.assetSlot)
        let actual = Set(names)

        if actual.count != names.count {
            issues.append("V4 semantic asset-slot mappings must be unique")
        }
        if actual != expectedRigAssetSlots {
            let missing = expectedRigAssetSlots.subtracting(actual).sorted()
            let unexpected = actual.subtracting(expectedRigAssetSlots).sorted()
            if !missing.isEmpty {
                issues.append("V4 asset mappings are missing: \(missing.joined(separator: ", "))")
            }
            if !unexpected.isEmpty {
                issues.append("V4 asset mappings are unexpected: \(unexpected.joined(separator: ", "))")
            }
        }

        let knownCells = Set(atlasSlots.map(\.cell))
        for mapping in rigSlotMappings {
            switch mapping.source {
            case let .atlas(cell, _):
                if !knownCells.contains(cell) {
                    issues.append(
                        "\(mapping.assetSlot) resolves to an unknown atlas cell"
                    )
                }
            case let .procedural(identifier):
                if identifier.isEmpty {
                    issues.append(
                        "\(mapping.assetSlot) has an empty procedural source"
                    )
                }
            }
        }

        return issues
    }

    private static func runtimeAsset(
        _ id: NexiRigV4RuntimeAssetID,
        _ resourceName: String,
        atlas: NexiRigV4AtlasID
    ) -> NexiRigV4RuntimeAsset {
        NexiRigV4RuntimeAsset(
            id: id,
            resourceName: resourceName,
            fileExtension: "png",
            pixelSize: expectedPixelSize,
            layout: .atlas(columns: 4, rows: 4),
            atlas: atlas
        )
    }

    private static func slot(
        _ atlas: NexiRigV4AtlasID,
        _ row: Int,
        _ column: Int,
        _ contentName: String,
        _ kind: NexiRigV4AtlasContentKind
    ) -> NexiRigV4AtlasSlot {
        NexiRigV4AtlasSlot(
            cell: NexiRigV4AtlasCell(
                atlas: atlas,
                row: row,
                column: column
            ),
            contentName: contentName,
            kind: kind
        )
    }

    private static func map(
        _ assetSlot: String,
        _ atlas: NexiRigV4AtlasID,
        _ row: Int,
        _ column: Int,
        mirroredHorizontally: Bool = false
    ) -> NexiRigV4SemanticAssetMapping {
        NexiRigV4SemanticAssetMapping(
            assetSlot: assetSlot,
            source: .atlas(
                cell: NexiRigV4AtlasCell(
                    atlas: atlas,
                    row: row,
                    column: column
                ),
                mirroredHorizontally: mirroredHorizontally
            )
        )
    }

    private static func procedural(
        _ assetSlot: String,
        _ identifier: String
    ) -> NexiRigV4SemanticAssetMapping {
        NexiRigV4SemanticAssetMapping(
            assetSlot: assetSlot,
            source: .procedural(identifier: identifier)
        )
    }
}
