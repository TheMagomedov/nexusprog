import Foundation

/// Connects the original 55-node production vocabulary to the current
/// articulated puppet. The type name remains for source compatibility with
/// V4 storyboard tooling; V5 promotes pupils, lids, forearms and paws to real
/// runtime controls while stage and contact shadow stay procedural.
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
    case .headBase, .leftCheek, .rightCheek:
      .composite(.headBase)
    case .muzzle:
      .layer(.muzzle)
    case .nose:
      .layer(.nose)
    case .lowerJaw, .tongue:
      .composite(.happyMouth)
    case .leftEyeWhite:
      .layer(.leftEye)
    case .leftIris, .leftEyeHighlight:
      .composite(.leftPupil)
    case .leftPupil:
      .layer(.leftPupil)
    case .rightEyeWhite:
      .layer(.rightEye)
    case .rightIris, .rightEyeHighlight:
      .composite(.rightPupil)
    case .rightPupil:
      .layer(.rightPupil)
    case .leftUpperLid:
      .layer(.leftLid)
    case .leftLowerLid:
      .layer(.leftLowerLid)
    case .rightUpperLid:
      .layer(.rightLid)
    case .rightLowerLid:
      .layer(.rightLowerLid)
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
    case .leftShoulder:
      .layer(.leftArm)
    case .leftForearm:
      .layer(.leftForearm)
    case .leftPaw:
      .layer(.leftPaw)
    case .rightShoulder:
      .layer(.rightArm)
    case .rightForearm:
      .layer(.rightForearm)
    case .rightPaw:
      .layer(.rightPaw)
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

/// Production entry point for the V5 Core Animation puppet.
enum NexiRigV5RuntimeBridge {
  /// The authored rig and manifests are immutable for the process lifetime.
  /// Cache their validation so constructing another native mascot does not
  /// rescan the complete node graph and atlas-slot manifest on the main actor.
  static let validationIssues: [String] = {
    var issues = NexiRigV5AssetCatalog.validationIssues
    issues += NexiSceneLibrary.rig.validationIssues

    let atlases = Set(NexiSceneLibrary.rig.nodes.compactMap(\.atlas))
    if !atlases.isSubset(of: NexiAtlasResourceCatalog.runtimeV5AtlasIDs) {
      issues.append("V5 rig references a non-runtime atlas")
    }

    let runtimeNodes = Set(NexiSceneLibrary.rig.nodes.map(\.id))
    let required: Set<NexiNodeID> = [
      .root, .body, .pelvis, .pelvisArt, .head, .tail, .tailTip,
      .leftPupil, .rightPupil, .leftLid, .rightLid,
      .leftLowerLid, .rightLowerLid,
      .leftForearm, .rightForearm, .leftPaw, .rightPaw,
      .neutralMouth, .happyMouth, .openMouth, .laughMouth,
      .grinMouth, .surpriseMouth, .poutMouth, .yawnMouth,
    ]
    for missing in required.subtracting(runtimeNodes) {
      issues.append("V5 rig is missing \(missing.rawValue)")
    }
    return issues
  }()

  static let runtimeRig: NexiRigDefinition = {
    precondition(
      validationIssues.isEmpty,
      "Nexi V5 production/runtime bridge is invalid"
    )
    return NexiSceneLibrary.rig
  }()
}
