import Foundation

// MARK: - Production rig vocabulary

/// A renderer-independent production specification for the next Nexi puppet.
///
/// V4 is intentionally separate from the shipping transform-only rig. It can
/// be adopted incrementally by a future renderer without changing the current
/// animation model or Core Animation implementation.
enum NexiRigV4NodeID: String, CaseIterable, Codable, Hashable, Sendable {
    case stage
    case contactShadow
    case characterRoot
    case pelvis
    case torso
    case bellyPatch
    case chestFur
    case neck
    case head
    case headBase
    case leftCheek
    case rightCheek
    case muzzle
    case nose
    case lowerJaw
    case tongue
    case leftEyeWhite
    case leftIris
    case leftPupil
    case leftEyeHighlight
    case leftUpperLid
    case leftLowerLid
    case rightEyeWhite
    case rightIris
    case rightPupil
    case rightEyeHighlight
    case rightUpperLid
    case rightLowerLid
    case leftBrow
    case rightBrow
    case hairTuft
    case leftEar
    case leftEarInner
    case rightEar
    case rightEarInner
    case leftShoulder
    case leftForearm
    case leftPaw
    case rightShoulder
    case rightForearm
    case rightPaw
    case leftHip
    case leftShin
    case leftFoot
    case rightHip
    case rightShin
    case rightFoot
    case tailBase
    case tailMid
    case tailTip
    case tailAccent
    case propRoot
    case propBack
    case propFront
    case fxBack
}

enum NexiRigV4Side: String, CaseIterable, Codable, Hashable, Sendable {
    case center
    case left
    case right
}

enum NexiRigV4NodeSemantic: String, CaseIterable, Codable, Hashable, Sendable {
    case stage
    case contactShadow
    case characterRoot
    case bodyControl
    case bodyArtwork
    case faceArtwork
    case eyeWhite
    case iris
    case pupil
    case eyeHighlight
    case eyelid
    case brow
    case hair
    case earArtwork
    case limbArtwork
    case pawArtwork
    case footArtwork
    case tailArtwork
    case tailAccent
    case propControl
    case attachmentLayer
    case effectLayer

    var requiresAssetSlot: Bool {
        switch self {
        case .contactShadow, .bodyArtwork, .faceArtwork, .eyeWhite,
             .iris, .pupil, .eyeHighlight, .eyelid, .brow, .hair,
             .earArtwork, .limbArtwork, .pawArtwork, .footArtwork,
             .tailArtwork, .tailAccent:
            true
        case .stage, .characterRoot, .bodyControl, .propControl,
             .attachmentLayer, .effectLayer:
            false
        }
    }
}

struct NexiRigV4Point: Codable, Equatable, Hashable, Sendable {
    let x: Double
    let y: Double

    static let center = Self(x: 0.5, y: 0.5)

    var isNormalized: Bool {
        x.isFinite && y.isFinite
            && (0...1).contains(x)
            && (0...1).contains(y)
    }
}

enum NexiRigV4SocketID: String, CaseIterable, Codable, Hashable, Sendable {
    case headTop
    case gazeOrigin
    case muzzleEffect
    case leftGrip
    case leftPalmEffect
    case rightGrip
    case rightPalmEffect
    case leftFootContact
    case rightFootContact
    case tailTipEffect
    case propBack
    case propFront
}

enum NexiRigV4AttachmentRole: String, CaseIterable, Codable, Hashable, Sendable {
    case smallProp
    case largeProp
    case effect
    case contactProbe
    case headwear
    case gazeProbe
}

struct NexiRigV4SocketDefinition: Codable, Equatable, Hashable, Sendable {
    let id: NexiRigV4SocketID
    let position: NexiRigV4Point
    let rotationDegrees: Double
    let accepts: Set<NexiRigV4AttachmentRole>
}

struct NexiRigV4NodeDefinition: Codable, Equatable, Sendable {
    let id: NexiRigV4NodeID
    let parent: NexiRigV4NodeID?
    let anchor: NexiRigV4Point
    /// Normalized bind position in the local coordinate space of `parent`.
    let bindPosition: NexiRigV4Point
    /// Must be unique among siblings so compositing is deterministic.
    let zIndex: Int
    let side: NexiRigV4Side
    let semantic: NexiRigV4NodeSemantic
    /// Logical slot resolved by an atlas/vector asset provider.
    let assetSlot: String?
    let sockets: [NexiRigV4SocketDefinition]
}

// MARK: - Face and paw variants

enum NexiRigV4EyePose: String, CaseIterable, Codable, Hashable, Sendable {
    case open
    case soft
    case wide
    case joyfulSquint
    case leftWink
    case rightWink
    case sleepy
    case closed
    case narrowed
}

enum NexiRigV4BrowPose: String, CaseIterable, Codable, Hashable, Sendable {
    case neutral
    case curious
    case joyful
    case mischievous
    case raised
    case concerned
    case sleepy
    case determined
    case proud
}

enum NexiRigV4MouthVariant: String, CaseIterable, Codable, Hashable, Sendable {
    case closedNeutral
    case softSmile
    case closedSmile
    case openSmile
    case grin
    case surpriseO
    case pondering
    case pout
    case yawn
    case phonemeA
    case phonemeE
    case phonemeO
}

struct NexiRigV4MouthDefinition: Codable, Equatable, Sendable {
    let id: NexiRigV4MouthVariant
    let assetSlot: String
    let jawOpen: Double
    let showsTeeth: Bool
    let showsTongue: Bool
}

enum NexiRigV4FaceVariant: String, CaseIterable, Codable, Hashable, Sendable {
    case attentive
    case curious
    case delighted
    case mischievous
    case surprised
    case concerned
    case sleepy
    case determined
    case proud
}

struct NexiRigV4FaceDefinition: Codable, Equatable, Sendable {
    let id: NexiRigV4FaceVariant
    let eyePose: NexiRigV4EyePose
    let browPose: NexiRigV4BrowPose
    let mouth: NexiRigV4MouthVariant
    let leftLidOpen: Double
    let rightLidOpen: Double
    let pupilScale: Double
    let cheekLift: Double
}

enum NexiRigV4PawVariant: String, CaseIterable, Codable, Hashable, Sendable {
    case relaxed
    case open
    case wave
    case point
    case gripSmall
    case gripWide
    case fist
    case thumbsUp
    case supporting
}

struct NexiRigV4PawDefinition: Codable, Equatable, Sendable {
    let id: NexiRigV4PawVariant
    let leftAssetSlot: String
    let rightAssetSlot: String
    let gripStrength: Double
    let accepts: Set<NexiRigV4AttachmentRole>
}

// MARK: - Animation channel contract

enum NexiRigV4Channel: String, CaseIterable, Codable, Hashable, Sendable {
    case bindPose
    case locomotion
    case ambient
    case secondary
    case attention
    case expression
    case action
    case attachments
    case effects
}

enum NexiRigV4BlendMode: String, CaseIterable, Codable, Hashable, Sendable {
    case absolute
    case additive
    case maskedOverride
    case contentReplacement
}

enum NexiRigV4AnimatedProperty: String, CaseIterable, Codable, Hashable, Sendable {
    case transform
    case opacity
    case contentVariant
    case maskPath
    case effectParameters
}

enum NexiRigV4ReducedMotionPolicy: String, CaseIterable, Codable, Hashable, Sendable {
    case essential
    case attenuated
    case disabled
}

struct NexiRigV4ChannelRule: Codable, Equatable, Sendable {
    let channel: NexiRigV4Channel
    let priority: Int
    let blendMode: NexiRigV4BlendMode
    let writes: Set<NexiRigV4AnimatedProperty>
    let semantics: Set<NexiRigV4NodeSemantic>
    /// Lower-priority channels paused while this channel owns a hero beat.
    let suspends: Set<NexiRigV4Channel>
    let reducedMotion: NexiRigV4ReducedMotionPolicy
    let minimumBlendDuration: TimeInterval
}

// MARK: - Definition and validation

struct NexiRigV4Definition: Equatable, Sendable {
    let version: Int
    let nodes: [NexiRigV4NodeDefinition]
    let mouths: [NexiRigV4MouthDefinition]
    let faces: [NexiRigV4FaceDefinition]
    let paws: [NexiRigV4PawDefinition]
    let channelRules: [NexiRigV4ChannelRule]

    func node(_ id: NexiRigV4NodeID) -> NexiRigV4NodeDefinition? {
        nodes.first { $0.id == id }
    }

    func socketOwner(_ id: NexiRigV4SocketID) -> NexiRigV4NodeID? {
        nodes.first { node in
            node.sockets.contains { $0.id == id }
        }?.id
    }

    func channelRule(_ id: NexiRigV4Channel) -> NexiRigV4ChannelRule? {
        channelRules.first { $0.channel == id }
    }

    var validationIssues: [String] {
        nodeValidationIssues
            + variantValidationIssues
            + channelValidationIssues
    }

    private var nodeValidationIssues: [String] {
        var issues: [String] = []

        if !(40...55).contains(nodes.count) {
            issues.append("V4 rig must contain 40...55 production nodes")
        }

        let ids = nodes.map(\.id)
        if Set(ids).count != ids.count {
            issues.append("V4 node identifiers must be unique")
        }
        let missingIDs = Set(NexiRigV4NodeID.allCases).subtracting(ids)
        if !missingIDs.isEmpty {
            issues.append("V4 rig is missing declared nodes")
        }

        let roots = nodes.filter { $0.parent == nil }
        if roots.count != 1 || roots.first?.id != .stage {
            issues.append("V4 rig must have stage as its only root")
        }

        let known = Set(ids)
        var siblingSlots: Set<NexiRigV4SiblingSlot> = []
        var assetSlots: Set<String> = []
        var socketIDs: Set<NexiRigV4SocketID> = []

        for node in nodes {
            if let parent = node.parent, !known.contains(parent) {
                issues.append("\(node.id.rawValue) has an unknown parent")
            }
            if node.parent == node.id {
                issues.append("\(node.id.rawValue) cannot parent itself")
            }
            if !node.anchor.isNormalized {
                issues.append("\(node.id.rawValue) has an invalid anchor")
            }
            if !node.bindPosition.isNormalized {
                issues.append("\(node.id.rawValue) has an invalid bind position")
            }
            if !(-100...100).contains(node.zIndex) {
                issues.append("\(node.id.rawValue) has an unsupported z-index")
            }

            let siblingSlot = NexiRigV4SiblingSlot(
                parent: node.parent,
                zIndex: node.zIndex
            )
            if !siblingSlots.insert(siblingSlot).inserted {
                issues.append("V4 siblings must have unique z-indices")
            }

            if node.semantic.requiresAssetSlot {
                guard let asset = node.assetSlot, !asset.isEmpty else {
                    issues.append("\(node.id.rawValue) requires an asset slot")
                    continue
                }
                if !assetSlots.insert(asset).inserted {
                    issues.append("V4 node asset slots must be unique")
                }
            }

            if node.id.rawValue.hasPrefix("left"), node.side != .left {
                issues.append("\(node.id.rawValue) must use the left side")
            }
            if node.id.rawValue.hasPrefix("right"), node.side != .right {
                issues.append("\(node.id.rawValue) must use the right side")
            }

            for socket in node.sockets {
                if !socketIDs.insert(socket.id).inserted {
                    issues.append("V4 socket identifiers must be unique")
                }
                if !socket.position.isNormalized
                    || !socket.rotationDegrees.isFinite
                {
                    issues.append("\(socket.id.rawValue) has an invalid bind pose")
                }
                if socket.accepts.isEmpty {
                    issues.append("\(socket.id.rawValue) accepts no attachments")
                }
            }
        }

        let missingSockets = Set(NexiRigV4SocketID.allCases)
            .subtracting(socketIDs)
        if !missingSockets.isEmpty {
            issues.append("V4 rig is missing required sockets")
        }

        for node in nodes {
            var visited: Set<NexiRigV4NodeID> = [node.id]
            var parent = node.parent
            while let current = parent {
                if !visited.insert(current).inserted {
                    issues.append("\(node.id.rawValue) participates in a cycle")
                    break
                }
                parent = nodes.first { $0.id == current }?.parent
            }
        }

        let expectedSocketOwners: [NexiRigV4SocketID: NexiRigV4NodeID] = [
            .headTop: .head,
            .gazeOrigin: .head,
            .muzzleEffect: .muzzle,
            .leftGrip: .leftPaw,
            .leftPalmEffect: .leftPaw,
            .rightGrip: .rightPaw,
            .rightPalmEffect: .rightPaw,
            .leftFootContact: .leftFoot,
            .rightFootContact: .rightFoot,
            .tailTipEffect: .tailTip,
            .propBack: .propBack,
            .propFront: .propFront,
        ]
        for (socket, owner) in expectedSocketOwners
        where socketOwner(socket) != owner {
            issues.append("\(socket.rawValue) is attached to the wrong node")
        }

        return issues
    }

    private var variantValidationIssues: [String] {
        var issues: [String] = []

        if Set(mouths.map(\.id)) != Set(NexiRigV4MouthVariant.allCases) {
            issues.append("V4 mouth catalog must define every mouth variant once")
        }
        for mouth in mouths {
            if mouth.assetSlot.isEmpty {
                issues.append("\(mouth.id.rawValue) has no mouth asset")
            }
            if !mouth.jawOpen.isFinite || !(0...1).contains(mouth.jawOpen) {
                issues.append("\(mouth.id.rawValue) has invalid jaw openness")
            }
        }

        if Set(faces.map(\.id)) != Set(NexiRigV4FaceVariant.allCases) {
            issues.append("V4 face catalog must define every face variant once")
        }
        let knownMouths = Set(mouths.map(\.id))
        for face in faces {
            if !knownMouths.contains(face.mouth) {
                issues.append("\(face.id.rawValue) uses an unknown mouth")
            }
            let scalarValues = [
                face.leftLidOpen,
                face.rightLidOpen,
                face.pupilScale,
                face.cheekLift,
            ]
            if scalarValues.contains(where: {
                !$0.isFinite || !(0...1).contains($0)
            }) {
                issues.append("\(face.id.rawValue) has an invalid face scalar")
            }
        }

        if Set(paws.map(\.id)) != Set(NexiRigV4PawVariant.allCases) {
            issues.append("V4 paw catalog must define every paw variant once")
        }
        for paw in paws {
            if paw.leftAssetSlot.isEmpty || paw.rightAssetSlot.isEmpty {
                issues.append("\(paw.id.rawValue) has an incomplete paw pair")
            }
            if !paw.gripStrength.isFinite
                || !(0...1).contains(paw.gripStrength)
            {
                issues.append("\(paw.id.rawValue) has invalid grip strength")
            }
        }

        return issues
    }

    private var channelValidationIssues: [String] {
        var issues: [String] = []
        let channelIDs = channelRules.map(\.channel)
        if Set(channelIDs) != Set(NexiRigV4Channel.allCases) {
            issues.append("V4 channel policy must define every channel once")
        }
        if Set(channelRules.map(\.priority)).count != channelRules.count {
            issues.append("V4 channel priorities must be unique")
        }

        let knownChannels = Set(channelIDs)
        for rule in channelRules {
            if rule.writes.isEmpty || rule.semantics.isEmpty {
                issues.append("\(rule.channel.rawValue) has an empty write scope")
            }
            if rule.suspends.contains(rule.channel) {
                issues.append("\(rule.channel.rawValue) cannot suspend itself")
            }
            if !rule.suspends.isSubset(of: knownChannels) {
                issues.append("\(rule.channel.rawValue) suspends an unknown channel")
            }
            if !rule.minimumBlendDuration.isFinite
                || !(0...0.5).contains(rule.minimumBlendDuration)
            {
                issues.append("\(rule.channel.rawValue) has invalid blend duration")
            }
        }

        if let bind = channelRule(.bindPose) {
            if bind.priority != channelRules.map(\.priority).min()
                || bind.semantics != Set(NexiRigV4NodeSemantic.allCases)
            {
                issues.append("V4 bind pose must be the base for every semantic")
            }
        }

        if let action = channelRule(.action),
           !action.suspends.isSuperset(of: [.attention, .secondary])
        {
            issues.append("V4 action must arbitrate attention and secondary motion")
        }

        return issues
    }
}

private struct NexiRigV4SiblingSlot: Hashable {
    let parent: NexiRigV4NodeID?
    let zIndex: Int
}

// MARK: - Production specification

enum NexiRigV4 {
    static let production = NexiRigV4Definition(
        version: 4,
        nodes: productionNodes,
        mouths: mouthDefinitions,
        faces: faceDefinitions,
        paws: pawDefinitions,
        channelRules: channelPolicy
    )

    private static let productionNodes: [NexiRigV4NodeDefinition] = [
        node(.stage, nil, .center, .center, 0, .center, .stage),
        node(
            .fxBack, .stage, .center, .center, -40, .center, .effectLayer
        ),
        node(
            .contactShadow, .stage, .center, point(0.5, 0.90), -30,
            .center, .contactShadow, "shadow.contact"
        ),
        node(
            .characterRoot, .stage, point(0.5, 0.86), .center, 0,
            .center, .characterRoot
        ),
        node(
            .tailBase, .characterRoot, point(0.84, 0.80),
            point(0.38, 0.68), -20, .center, .tailArtwork, "tail.base"
        ),
        node(
            .propBack, .characterRoot, .center, .center, -10,
            .center, .attachmentLayer, nil,
            [socket(.propBack, .center, [.largeProp, .effect])]
        ),
        node(
            .pelvis, .characterRoot, point(0.5, 0.72),
            point(0.5, 0.70), 0, .center, .bodyControl
        ),
        node(
            .propRoot, .characterRoot, .center, .center, 10,
            .center, .propControl
        ),
        node(
            .propFront, .characterRoot, .center, .center, 20,
            .center, .attachmentLayer, nil,
            [socket(.propFront, .center, [.smallProp, .largeProp, .effect])]
        ),
        node(
            .torso, .pelvis, point(0.5, 0.76), point(0.5, 0.48), 0,
            .center, .bodyArtwork, "body.torso"
        ),
        node(
            .leftHip, .pelvis, point(0.5, 0.16), point(0.40, 0.72), 10,
            .left, .limbArtwork, "leg.left.upper"
        ),
        node(
            .rightHip, .pelvis, point(0.5, 0.16), point(0.60, 0.72), 11,
            .right, .limbArtwork, "leg.right.upper"
        ),
        node(
            .bellyPatch, .torso, .center, point(0.5, 0.56), 0,
            .center, .bodyArtwork, "body.bellyPatch"
        ),
        node(
            .chestFur, .torso, point(0.5, 0.82), point(0.5, 0.22), 1,
            .center, .bodyArtwork, "body.chestFur"
        ),
        node(
            .leftShoulder, .torso, point(0.58, 0.12),
            point(0.24, 0.25), 4, .left, .limbArtwork, "arm.left.upper"
        ),
        node(
            .rightShoulder, .torso, point(0.42, 0.12),
            point(0.76, 0.25), 5, .right, .limbArtwork, "arm.right.upper"
        ),
        node(
            .neck, .torso, point(0.5, 0.78), point(0.5, 0.06), 10,
            .center, .bodyControl
        ),
        node(
            .head, .neck, point(0.5, 0.74), point(0.5, 0.08), 0,
            .center, .bodyControl, nil,
            [
                socket(.headTop, point(0.5, 0.04), [.headwear, .effect]),
                socket(.gazeOrigin, point(0.5, 0.51), [.gazeProbe]),
            ]
        ),
        node(
            .leftEar, .head, point(0.62, 0.90), point(0.27, 0.22), -10,
            .left, .earArtwork, "ear.left.outer"
        ),
        node(
            .rightEar, .head, point(0.38, 0.90), point(0.73, 0.22), -9,
            .right, .earArtwork, "ear.right.outer"
        ),
        node(
            .headBase, .head, point(0.5, 0.72), point(0.5, 0.52), 0,
            .center, .faceArtwork, "face.headBase"
        ),
        node(
            .leftCheek, .head, point(0.68, 0.52), point(0.33, 0.66), 1,
            .left, .faceArtwork, "face.cheek.left"
        ),
        node(
            .rightCheek, .head, point(0.32, 0.52), point(0.67, 0.66), 2,
            .right, .faceArtwork, "face.cheek.right"
        ),
        node(
            .muzzle, .head, point(0.5, 0.56), point(0.5, 0.68), 3,
            .center, .faceArtwork, "face.muzzle", [
                socket(.muzzleEffect, point(0.5, 0.64), [.effect]),
            ]
        ),
        node(
            .leftEyeWhite, .head, .center, point(0.38, 0.48), 4,
            .left, .eyeWhite, "eye.left.white"
        ),
        node(
            .rightEyeWhite, .head, .center, point(0.62, 0.48), 5,
            .right, .eyeWhite, "eye.right.white"
        ),
        node(
            .leftUpperLid, .head, point(0.5, 0.88), point(0.38, 0.47), 6,
            .left, .eyelid, "eye.left.lid.upper"
        ),
        node(
            .rightUpperLid, .head, point(0.5, 0.88), point(0.62, 0.47), 7,
            .right, .eyelid, "eye.right.lid.upper"
        ),
        node(
            .leftLowerLid, .head, point(0.5, 0.12), point(0.38, 0.53), 8,
            .left, .eyelid, "eye.left.lid.lower"
        ),
        node(
            .rightLowerLid, .head, point(0.5, 0.12), point(0.62, 0.53), 9,
            .right, .eyelid, "eye.right.lid.lower"
        ),
        node(
            .leftBrow, .head, point(0.5, 0.72), point(0.38, 0.35), 10,
            .left, .brow, "brow.left"
        ),
        node(
            .rightBrow, .head, point(0.5, 0.72), point(0.62, 0.35), 11,
            .right, .brow, "brow.right"
        ),
        node(
            .hairTuft, .head, point(0.5, 0.82), point(0.5, 0.08), 12,
            .center, .hair, "head.hairTuft"
        ),
        node(
            .nose, .muzzle, point(0.5, 0.72), point(0.5, 0.30), 0,
            .center, .faceArtwork, "face.nose"
        ),
        node(
            .lowerJaw, .muzzle, point(0.5, 0.08), point(0.5, 0.68), 1,
            .center, .faceArtwork, "mouth.lowerJaw"
        ),
        node(
            .tongue, .lowerJaw, point(0.5, 0.82), point(0.5, 0.64), 0,
            .center, .faceArtwork, "mouth.tongue"
        ),
        node(
            .leftIris, .leftEyeWhite, .center, .center, 0,
            .left, .iris, "eye.left.iris"
        ),
        node(
            .leftPupil, .leftIris, .center, .center, 0,
            .left, .pupil, "eye.left.pupil"
        ),
        node(
            .leftEyeHighlight, .leftPupil, .center, point(0.38, 0.34), 0,
            .left, .eyeHighlight, "eye.left.highlight"
        ),
        node(
            .rightIris, .rightEyeWhite, .center, .center, 0,
            .right, .iris, "eye.right.iris"
        ),
        node(
            .rightPupil, .rightIris, .center, .center, 0,
            .right, .pupil, "eye.right.pupil"
        ),
        node(
            .rightEyeHighlight, .rightPupil, .center, point(0.38, 0.34), 0,
            .right, .eyeHighlight, "eye.right.highlight"
        ),
        node(
            .leftEarInner, .leftEar, point(0.5, 0.82), .center, 0,
            .left, .earArtwork, "ear.left.inner"
        ),
        node(
            .rightEarInner, .rightEar, point(0.5, 0.82), .center, 0,
            .right, .earArtwork, "ear.right.inner"
        ),
        node(
            .leftForearm, .leftShoulder, point(0.54, 0.12),
            point(0.46, 0.82), 0, .left, .limbArtwork, "arm.left.forearm"
        ),
        node(
            .leftPaw, .leftForearm, point(0.5, 0.14),
            point(0.48, 0.86), 0, .left, .pawArtwork, "paw.left.relaxed",
            [
                socket(.leftGrip, point(0.52, 0.48), [.smallProp, .largeProp]),
                socket(.leftPalmEffect, point(0.5, 0.42), [.effect]),
            ]
        ),
        node(
            .rightForearm, .rightShoulder, point(0.46, 0.12),
            point(0.54, 0.82), 0, .right, .limbArtwork, "arm.right.forearm"
        ),
        node(
            .rightPaw, .rightForearm, point(0.5, 0.14),
            point(0.52, 0.86), 0, .right, .pawArtwork, "paw.right.relaxed",
            [
                socket(.rightGrip, point(0.48, 0.48), [.smallProp, .largeProp]),
                socket(.rightPalmEffect, point(0.5, 0.42), [.effect]),
            ]
        ),
        node(
            .leftShin, .leftHip, point(0.5, 0.10), point(0.48, 0.86), 0,
            .left, .limbArtwork, "leg.left.shin"
        ),
        node(
            .leftFoot, .leftShin, point(0.54, 0.18), point(0.46, 0.88), 0,
            .left, .footArtwork, "foot.left", [
                socket(.leftFootContact, point(0.52, 0.94), [.contactProbe]),
            ]
        ),
        node(
            .rightShin, .rightHip, point(0.5, 0.10), point(0.52, 0.86), 0,
            .right, .limbArtwork, "leg.right.shin"
        ),
        node(
            .rightFoot, .rightShin, point(0.46, 0.18), point(0.54, 0.88), 0,
            .right, .footArtwork, "foot.right", [
                socket(.rightFootContact, point(0.48, 0.94), [.contactProbe]),
            ]
        ),
        node(
            .tailMid, .tailBase, point(0.82, 0.80), point(0.28, 0.42), 0,
            .center, .tailArtwork, "tail.mid"
        ),
        node(
            .tailTip, .tailMid, point(0.80, 0.78), point(0.30, 0.34), 0,
            .center, .tailArtwork, "tail.tip", [
                socket(.tailTipEffect, point(0.18, 0.22), [.effect]),
            ]
        ),
        node(
            .tailAccent, .tailTip, point(0.82, 0.80), point(0.30, 0.28), 0,
            .center, .tailAccent, "tail.tip.accent"
        ),
    ]

    private static let mouthDefinitions: [NexiRigV4MouthDefinition] = [
        mouth(.closedNeutral, 0, false, false),
        mouth(.softSmile, 0.05, false, false),
        mouth(.closedSmile, 0.08, false, false),
        mouth(.openSmile, 0.48, false, true),
        mouth(.grin, 0.34, true, true),
        mouth(.surpriseO, 0.62, false, false),
        mouth(.pondering, 0.12, false, false),
        mouth(.pout, 0.10, false, false),
        mouth(.yawn, 0.92, false, true),
        mouth(.phonemeA, 0.66, false, true),
        mouth(.phonemeE, 0.36, true, false),
        mouth(.phonemeO, 0.58, false, false),
    ]

    private static let faceDefinitions: [NexiRigV4FaceDefinition] = [
        face(.attentive, .open, .neutral, .softSmile, 1, 1, 1, 0.12),
        face(.curious, .wide, .curious, .pondering, 1, 1, 1, 0.08),
        face(
            .delighted, .joyfulSquint, .joyful, .openSmile,
            0.58, 0.58, 0.92, 0.72
        ),
        face(
            .mischievous, .leftWink, .mischievous, .grin,
            0.08, 0.88, 0.96, 0.45
        ),
        face(.surprised, .wide, .raised, .surpriseO, 1, 1, 0.82, 0),
        face(.concerned, .soft, .concerned, .pout, 0.78, 0.78, 1, 0.06),
        face(.sleepy, .sleepy, .sleepy, .yawn, 0.22, 0.22, 0.94, 0.10),
        face(
            .determined, .narrowed, .determined, .closedSmile,
            0.62, 0.62, 0.96, 0.20
        ),
        face(.proud, .soft, .proud, .grin, 0.76, 0.76, 0.98, 0.46),
    ]

    private static let pawDefinitions: [NexiRigV4PawDefinition] = [
        paw(.relaxed, 0, []),
        paw(.open, 0.05, [.effect]),
        paw(.wave, 0.08, [.effect]),
        paw(.point, 0.18, [.effect]),
        paw(.gripSmall, 0.72, [.smallProp]),
        paw(.gripWide, 0.88, [.largeProp]),
        paw(.fist, 1, []),
        paw(.thumbsUp, 0.84, [.effect]),
        paw(.supporting, 0.52, [.smallProp, .largeProp]),
    ]

    private static let channelPolicy: [NexiRigV4ChannelRule] = [
        rule(
            .bindPose, 0, .absolute,
            Set(NexiRigV4AnimatedProperty.allCases),
            Set(NexiRigV4NodeSemantic.allCases), [], .essential, 0
        ),
        rule(
            .locomotion, 10, .additive, [.transform],
            [.characterRoot, .bodyControl, .limbArtwork, .footArtwork,
             .contactShadow], [], .attenuated, 0.16
        ),
        rule(
            .ambient, 20, .additive, [.transform, .opacity],
            [.bodyArtwork, .bodyControl, .tailArtwork, .tailAccent,
             .earArtwork, .hair], [], .attenuated, 0.18
        ),
        rule(
            .secondary, 30, .additive, [.transform],
            [.tailArtwork, .tailAccent, .earArtwork, .hair,
             .limbArtwork, .pawArtwork], [], .disabled, 0.12
        ),
        rule(
            .attention, 40, .additive, [.transform, .opacity],
            [.bodyControl, .eyeWhite, .iris, .pupil, .eyeHighlight,
             .eyelid, .brow, .earArtwork], [], .attenuated, 0.10
        ),
        rule(
            .expression, 50, .maskedOverride,
            [.transform, .opacity, .contentVariant, .maskPath],
            [.faceArtwork, .eyeWhite, .iris, .pupil, .eyeHighlight,
             .eyelid, .brow], [], .essential, 0.08
        ),
        rule(
            .action, 60, .absolute,
            [.transform, .opacity, .contentVariant, .maskPath],
            [.characterRoot, .bodyControl, .bodyArtwork, .faceArtwork,
             .eyeWhite, .iris, .pupil, .eyeHighlight, .eyelid, .brow,
             .hair, .earArtwork, .limbArtwork, .pawArtwork, .footArtwork,
             .tailArtwork, .tailAccent],
            [.attention, .secondary], .attenuated, 0.14
        ),
        rule(
            .attachments, 70, .contentReplacement,
            [.transform, .opacity, .contentVariant],
            [.propControl, .attachmentLayer, .pawArtwork],
            [], .attenuated, 0.12
        ),
        rule(
            .effects, 80, .absolute,
            [.transform, .opacity, .contentVariant, .effectParameters],
            [.contactShadow, .attachmentLayer, .effectLayer],
            [], .disabled, 0.10
        ),
    ]

    private static func point(_ x: Double, _ y: Double) -> NexiRigV4Point {
        NexiRigV4Point(x: x, y: y)
    }

    private static func socket(
        _ id: NexiRigV4SocketID,
        _ position: NexiRigV4Point,
        _ accepts: Set<NexiRigV4AttachmentRole>,
        rotation: Double = 0
    ) -> NexiRigV4SocketDefinition {
        NexiRigV4SocketDefinition(
            id: id,
            position: position,
            rotationDegrees: rotation,
            accepts: accepts
        )
    }

    private static func node(
        _ id: NexiRigV4NodeID,
        _ parent: NexiRigV4NodeID?,
        _ anchor: NexiRigV4Point,
        _ bindPosition: NexiRigV4Point,
        _ zIndex: Int,
        _ side: NexiRigV4Side,
        _ semantic: NexiRigV4NodeSemantic,
        _ assetSlot: String? = nil,
        _ sockets: [NexiRigV4SocketDefinition] = []
    ) -> NexiRigV4NodeDefinition {
        NexiRigV4NodeDefinition(
            id: id,
            parent: parent,
            anchor: anchor,
            bindPosition: bindPosition,
            zIndex: zIndex,
            side: side,
            semantic: semantic,
            assetSlot: assetSlot,
            sockets: sockets
        )
    }

    private static func mouth(
        _ id: NexiRigV4MouthVariant,
        _ jawOpen: Double,
        _ showsTeeth: Bool,
        _ showsTongue: Bool
    ) -> NexiRigV4MouthDefinition {
        NexiRigV4MouthDefinition(
            id: id,
            assetSlot: "mouth.\(id.rawValue)",
            jawOpen: jawOpen,
            showsTeeth: showsTeeth,
            showsTongue: showsTongue
        )
    }

    private static func face(
        _ id: NexiRigV4FaceVariant,
        _ eyePose: NexiRigV4EyePose,
        _ browPose: NexiRigV4BrowPose,
        _ mouth: NexiRigV4MouthVariant,
        _ leftLidOpen: Double,
        _ rightLidOpen: Double,
        _ pupilScale: Double,
        _ cheekLift: Double
    ) -> NexiRigV4FaceDefinition {
        NexiRigV4FaceDefinition(
            id: id,
            eyePose: eyePose,
            browPose: browPose,
            mouth: mouth,
            leftLidOpen: leftLidOpen,
            rightLidOpen: rightLidOpen,
            pupilScale: pupilScale,
            cheekLift: cheekLift
        )
    }

    private static func paw(
        _ id: NexiRigV4PawVariant,
        _ gripStrength: Double,
        _ accepts: Set<NexiRigV4AttachmentRole>
    ) -> NexiRigV4PawDefinition {
        NexiRigV4PawDefinition(
            id: id,
            leftAssetSlot: "paw.left.\(id.rawValue)",
            rightAssetSlot: "paw.right.\(id.rawValue)",
            gripStrength: gripStrength,
            accepts: accepts
        )
    }

    private static func rule(
        _ channel: NexiRigV4Channel,
        _ priority: Int,
        _ blendMode: NexiRigV4BlendMode,
        _ writes: Set<NexiRigV4AnimatedProperty>,
        _ semantics: Set<NexiRigV4NodeSemantic>,
        _ suspends: Set<NexiRigV4Channel>,
        _ reducedMotion: NexiRigV4ReducedMotionPolicy,
        _ minimumBlendDuration: TimeInterval
    ) -> NexiRigV4ChannelRule {
        NexiRigV4ChannelRule(
            channel: channel,
            priority: priority,
            blendMode: blendMode,
            writes: writes,
            semantics: semantics,
            suspends: suspends,
            reducedMotion: reducedMotion,
            minimumBlendDuration: minimumBlendDuration
        )
    }
}
