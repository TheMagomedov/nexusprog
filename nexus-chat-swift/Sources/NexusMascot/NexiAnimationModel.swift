import CoreGraphics
import Foundation

enum NexiNodeID: String, CaseIterable, Codable, Hashable, Sendable {
    case root
    case body
    case pelvis
    case tail
    case tailTip
    case torso
    case leftLeg
    case rightLeg
    case leftFoot
    case rightFoot
    case leftArm
    case rightArm
    case waveArm
    case waveForearm
    case wavePaw
    case head
    case leftEar
    case rightEar
    case leftEarInner
    case rightEarInner
    case hairTuft
    case headBase
    case eyes
    case leftEye
    case rightEye
    case leftLid
    case rightLid
    case closedEyes
    case happyMouth
    case surpriseMouth
    case neutralBrows
    case leftBrow
    case rightBrow
    case curiousBrows
    case curiousLeftBrow
    case curiousRightBrow
    case prop
    case accentA
    case accentB
}

enum NexiAtlasID: String, CaseIterable, Codable, Hashable, Sendable {
    case character
    case face
    case headBase
    case v4Body
    case v4Head
    case v4ExpressionPaw
    case v4PropFX
    case v4Neutral
}

struct NexiNormalizedRect: Codable, Equatable, Sendable {
    let x: Double
    let y: Double
    let width: Double
    let height: Double

    static func pixels(
        x: Double,
        y: Double,
        width: Double,
        height: Double,
        atlasWidth: Double,
        atlasHeight: Double
    ) -> Self {
        Self(
            x: x / atlasWidth,
            y: y / atlasHeight,
            width: width / atlasWidth,
            height: height / atlasHeight
        )
    }

    var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }

    var isValid: Bool {
        x >= 0 && y >= 0 && width > 0 && height > 0
            && x + width <= 1.000_001
            && y + height <= 1.000_001
    }
}

struct NexiRigNodeDefinition: Equatable, Sendable {
    let id: NexiNodeID
    let parent: NexiNodeID?
    let atlas: NexiAtlasID?
    let contentsRect: NexiNormalizedRect?
    let frame: CGRect
    let pivot: CGPoint
    let zIndex: Int
    let baseOpacity: Float
}

struct NexiRigDefinition: Sendable {
    static let canvasSize = CGSize(width: 256, height: 256)
    let nodes: [NexiRigNodeDefinition]

    var validationIssues: [String] {
        var issues: [String] = []
        let ids = nodes.map(\.id)
        if Set(ids).count != ids.count {
            issues.append("Rig node identifiers must be unique")
        }

        let known = Set(ids)
        for node in nodes {
            if let parent = node.parent, !known.contains(parent) {
                issues.append("\(node.id.rawValue) has unknown parent")
            }
            if (node.atlas == nil) != (node.contentsRect == nil) {
                issues.append("\(node.id.rawValue) has incomplete atlas data")
            }
            if let rect = node.contentsRect, !rect.isValid {
                issues.append("\(node.id.rawValue) has invalid atlas rect")
            }
            if !(0...1).contains(node.pivot.x)
                || !(0...1).contains(node.pivot.y)
            {
                issues.append("\(node.id.rawValue) has invalid pivot")
            }
        }

        for node in nodes {
            var visited: Set<NexiNodeID> = [node.id]
            var parent = node.parent
            while let current = parent {
                if visited.contains(current) {
                    issues.append("\(node.id.rawValue) participates in a cycle")
                    break
                }
                visited.insert(current)
                parent = nodes.first(where: { $0.id == current })?.parent
            }
        }
        return issues
    }
}

enum NexiTiming: Equatable, Sendable {
    case linear
    case easeInOut
    case easeOut
    case spring
}

struct NexiTransformValue: Equatable, Sendable {
    let x: Double
    let y: Double
    let rotationDegrees: Double
    let scaleX: Double
    let scaleY: Double

    static let identity = Self(
        x: 0,
        y: 0,
        rotationDegrees: 0,
        scaleX: 1,
        scaleY: 1
    )

    static func offset(
        x: Double = 0,
        y: Double = 0,
        rotation: Double = 0,
        scaleX: Double = 1,
        scaleY: Double = 1
    ) -> Self {
        Self(
            x: x,
            y: y,
            rotationDegrees: rotation,
            scaleX: scaleX,
            scaleY: scaleY
        )
    }
}

struct NexiTransformKeyframe: Equatable, Sendable {
    let time: Double
    let value: NexiTransformValue
    let timing: NexiTiming
}

struct NexiOpacityKeyframe: Equatable, Sendable {
    let time: Double
    let value: Float
    let timing: NexiTiming
}

struct NexiTransformTrack: Equatable, Sendable {
    let node: NexiNodeID
    let keyframes: [NexiTransformKeyframe]
}

struct NexiOpacityTrack: Equatable, Sendable {
    let node: NexiNodeID
    let keyframes: [NexiOpacityKeyframe]
}

enum NexiClipLoop: Equatable, Sendable {
    case once
    case forever
}

struct NexiClipDefinition: Equatable, Sendable {
    let id: String
    let duration: TimeInterval
    let loop: NexiClipLoop
    let transformTracks: [NexiTransformTrack]
    let opacityTracks: [NexiOpacityTrack]

    var validationIssues: [String] {
        var issues: [String] = []
        if duration <= 0 {
            issues.append("\(id) has a non-positive duration")
        }
        let transformNodes = transformTracks.map(\.node)
        if Set(transformNodes).count != transformNodes.count {
            issues.append("\(id) contains duplicate transform tracks")
        }
        let opacityNodes = opacityTracks.map(\.node)
        if Set(opacityNodes).count != opacityNodes.count {
            issues.append("\(id) contains duplicate opacity tracks")
        }
        for track in transformTracks {
            issues += Self.validate(
                times: track.keyframes.map(\.time),
                clipID: id,
                node: track.node
            )
        }
        for track in opacityTracks {
            issues += Self.validate(
                times: track.keyframes.map(\.time),
                clipID: id,
                node: track.node
            )
            if track.keyframes.contains(where: {
                $0.value < 0 || $0.value > 1
            }) {
                issues.append("\(id) has opacity outside 0...1")
            }
        }
        return issues
    }

    private static func validate(
        times: [Double],
        clipID: String,
        node: NexiNodeID
    ) -> [String] {
        guard times.count >= 2 else {
            return ["\(clipID).\(node.rawValue) needs at least two frames"]
        }
        if times.first != 0 || times.last != 1 {
            return ["\(clipID).\(node.rawValue) must span 0...1"]
        }
        if zip(times, times.dropFirst()).contains(where: { $0 >= $1 }) {
            return ["\(clipID).\(node.rawValue) times are not monotonic"]
        }
        return []
    }
}

struct NexiWeightedClip: Equatable, Sendable {
    let clip: NexiClipDefinition
    let weight: UInt32
}

enum NexiExpression: Equatable, Sendable {
    case happy
    case curious
    case surprised
    case sleepy
}

enum NexiPropKind: Equatable, Sendable {
    case none
    case paperPlane
    case phone
    case magnifier
    case sleep
    case note
    case chatBubbles
    case archiveBox
    case map
    case telescope
    case photoFrame
    case wateringCan
    case chatPlant
    case star
    case constellation
    case footprints
    case idea
}

struct NexiSceneDefinition: Equatable, Sendable {
    let id: NexiSceneID
    let expression: NexiExpression
    let prop: NexiPropKind
    let intro: NexiClipDefinition
    let ambient: NexiClipDefinition
    let moments: [NexiWeightedClip]

    var validationIssues: [String] {
        var issues = intro.validationIssues + ambient.validationIssues
        if moments.count < 4 {
            issues.append("\(id.rawValue) needs at least four autonomous moments")
        }
        if moments.contains(where: { $0.weight == 0 }) {
            issues.append("\(id.rawValue) contains a zero-weight clip")
        }
        for item in moments {
            issues += item.clip.validationIssues
        }
        return issues
    }
}

struct NexiSeededGenerator: RandomNumberGenerator, Equatable, Sendable {
    private(set) var state: UInt64

    init(seed: UInt64) {
        state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}

struct NexiSceneDirector: Sendable {
    private var generator: NexiSeededGenerator
    private var lastMomentID: String?

    init(seed: UInt64) {
        generator = NexiSeededGenerator(seed: seed)
    }

    mutating func nextMoment(
        from scene: NexiSceneDefinition
    ) -> NexiClipDefinition {
        let clip = choose(scene.moments, excluding: lastMomentID)
        lastMomentID = clip.id
        return clip
    }

    mutating func nextIdleDelay() -> TimeInterval {
        3.2 + Double(generator.next() % 3_600) / 1_000
    }

    mutating func nextBlinkDelay() -> TimeInterval {
        2.2 + Double(generator.next() % 3_000) / 1_000
    }

    mutating func nextGazeDelay() -> TimeInterval {
        1.5 + Double(generator.next() % 2_300) / 1_000
    }

    mutating func nextGazeHold() -> TimeInterval {
        0.55 + Double(generator.next() % 900) / 1_000
    }

    mutating func nextGazeVector() -> CGPoint {
        let x = Double(Int(generator.next() % 1_401) - 700) / 1_000
        let y = Double(Int(generator.next() % 801) - 400) / 1_000
        return CGPoint(x: x, y: y)
    }

    mutating func shouldDoubleBlink() -> Bool {
        generator.next() % 7 == 0
    }

    private mutating func choose(
        _ source: [NexiWeightedClip],
        excluding previous: String?
    ) -> NexiClipDefinition {
        let candidates = source.filter { item in
            source.count < 2 || item.clip.id != previous
        }
        let total = candidates.reduce(UInt32.zero) { $0 + $1.weight }
        guard total > 0 else {
            return candidates.first?.clip ?? source[0].clip
        }
        var target = UInt32(generator.next() % UInt64(total))
        for item in candidates {
            if target < item.weight {
                return item.clip
            }
            target -= item.weight
        }
        return candidates[candidates.count - 1].clip
    }
}
