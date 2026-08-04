import Foundation

/// Connects the 55-node production vocabulary to the compact atlas-backed
/// Core Animation puppet. Several logical controls share one rendered sprite
/// today (for example iris, pupil and highlight are baked into an eye cell),
/// while stage and contact shadow are procedural renderer layers.
enum NexiRigV4RuntimeBinding: Equatable, Sendable {
    case layer(NexiNodeID)
    case composite(NexiNodeID)
    case procedural

    var renderedNode: NexiNodeID? {
        switch self {
        case .layer(let node), .composite(let node):
            node
        case .procedural:
            nil
        }
    }
}

enum NexiRigV4RuntimeBridge {
    static var runtimeRig: NexiRigDefinition {
        precondition(
            validationIssues.isEmpty,
            "Nexi V4 production/runtime bridge is invalid"
        )
        return NexiSceneLibrary.rig
    }

    static var validationIssues: [String] {
        var issues = NexiRigV4.production.validationIssues
        issues += NexiRigV4AssetCatalog.validationIssues
        issues += NexiSceneLibrary.rig.validationIssues

        let runtimeNodes = Set(NexiSceneLibrary.rig.nodes.map(\.id))
        for logicalNode in NexiRigV4NodeID.allCases {
            guard let renderedNode = binding(for: logicalNode).renderedNode
            else { continue }
            if !runtimeNodes.contains(renderedNode) {
                issues.append(
                    "\(logicalNode.rawValue) maps to missing runtime node "
                        + renderedNode.rawValue
                )
            }
        }
        return issues
    }

    static func binding(
        for node: NexiRigV4NodeID
    ) -> NexiRigV4RuntimeBinding {
        switch node {
        case .stage, .contactShadow:
            .procedural
        case .characterRoot:
            .layer(.root)
        case .pelvis:
            .layer(.pelvis)
        case .torso:
            .layer(.torso)
        case .bellyPatch, .chestFur, .neck:
            .composite(.torso)
        case .head:
            .layer(.head)
        case .headBase, .leftCheek, .rightCheek, .muzzle, .nose:
            .composite(.headBase)
        case .lowerJaw, .tongue:
            .composite(.happyMouth)
        case .leftEyeWhite, .leftIris, .leftPupil, .leftEyeHighlight:
            .composite(.leftEye)
        case .rightEyeWhite, .rightIris, .rightPupil, .rightEyeHighlight:
            .composite(.rightEye)
        case .leftUpperLid, .leftLowerLid:
            .composite(.leftLid)
        case .rightUpperLid, .rightLowerLid:
            .composite(.rightLid)
        case .leftBrow:
            .layer(.leftBrow)
        case .rightBrow:
            .layer(.rightBrow)
        case .hairTuft:
            .layer(.hairTuft)
        case .leftEar:
            .layer(.leftEar)
        case .leftEarInner:
            .layer(.leftEarInner)
        case .rightEar:
            .layer(.rightEar)
        case .rightEarInner:
            .layer(.rightEarInner)
        case .leftShoulder, .leftForearm, .leftPaw:
            .composite(.leftArm)
        case .rightShoulder, .rightForearm, .rightPaw:
            .composite(.rightArm)
        case .leftHip, .leftShin:
            .composite(.leftLeg)
        case .leftFoot:
            .layer(.leftFoot)
        case .rightHip, .rightShin:
            .composite(.rightLeg)
        case .rightFoot:
            .layer(.rightFoot)
        case .tailBase, .tailMid:
            .composite(.tail)
        case .tailTip:
            .layer(.tailTip)
        case .tailAccent:
            .composite(.tail)
        case .propRoot:
            .layer(.prop)
        case .propBack, .propFront:
            .composite(.prop)
        case .fxBack:
            .layer(.accentA)
        }
    }
}
