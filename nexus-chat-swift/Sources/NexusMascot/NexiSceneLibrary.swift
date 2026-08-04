import CoreGraphics
import Foundation

enum NexiSceneLibrary {
  static let rig = NexiRigDefinition(nodes: rigNodes)

  static let scenes: [NexiSceneID: NexiSceneDefinition] = {
    Dictionary(
      uniqueKeysWithValues: NexiSceneID.allCases.map {
        ($0, makeScene($0))
      }
    )
  }()

  static func definition(for id: NexiSceneID) -> NexiSceneDefinition {
    // `allCases` and the dictionary are built from the same source.
    scenes[id]!
  }

  /// V5 runtime puppet assembled from genuinely independent production
  /// layers. Joint groups keep canvas coordinates so authored story tracks
  /// can overlap shoulder, forearm, paw, gaze and tail follow-through.
  private static let rigNodes: [NexiRigNodeDefinition] = [
    group(.root, parent: nil, pivot: CGPoint(x: 0.5, y: 0.86), z: 0),
    group(.tail, parent: .root, pivot: CGPoint(x: 0.535, y: 0.67), z: 1),
    art(
      .tailBaseArt,
      parent: .tail,
      atlas: .v5Body,
      pixels: (575, 935, 331, 251, 1_254, 1_254),
      frame: CGRect(x: 4, y: 126, width: 142, height: 108),
      pivot: CGPoint(x: 0.5, y: 0.5),
      z: 1
    ),
    group(.tailTip, parent: .tail, pivot: CGPoint(x: 0.397, y: 0.80), z: 2),
    art(
      .tailTipArt,
      parent: .tailTip,
      atlas: .v5Body,
      pixels: (973, 944, 203, 238, 1_254, 1_254),
      frame: CGRect(x: 12, y: 111, width: 94, height: 110),
      pivot: CGPoint(x: 0.5, y: 0.5),
      z: 1
    ),
    group(.body, parent: .root, pivot: CGPoint(x: 0.5, y: 0.82), z: 3),
    group(.pelvis, parent: .body, pivot: CGPoint(x: 0.5, y: 0.73), z: 1),
    art(
      .pelvisArt,
      parent: .pelvis,
      atlas: .v5Body,
      pixels: (77, 91, 211, 170, 1_254, 1_254),
      frame: CGRect(x: 87, y: 146, width: 82, height: 66),
      pivot: CGPoint(x: 0.5, y: 0.2),
      z: 1
    ),
    art(
      .torso,
      parent: .body,
      atlas: .v5Body,
      pixels: (377, 68, 214, 277, 1_254, 1_254),
      frame: CGRect(x: 85, y: 108, width: 86, height: 111),
      pivot: CGPoint(x: 0.5, y: 0.16),
      z: 3
    ),
    group(.leftLeg, parent: .pelvis, pivot: CGPoint(x: 0.43, y: 0.66), z: 2),
    art(
      .leftLegArt,
      parent: .leftLeg,
      atlas: .v5Body,
      pixels: (114, 693, 114, 211, 1_254, 1_254),
      frame: CGRect(x: 100, y: 178, width: 29, height: 54),
      pivot: CGPoint(x: 0.5, y: 0.12),
      z: 1
    ),
    art(
      .leftFoot,
      parent: .leftLeg,
      atlas: .v5Body,
      pixels: (55, 994, 160, 158, 1_254, 1_254),
      frame: CGRect(x: 82, y: 210, width: 46, height: 43),
      pivot: CGPoint(x: 0.56, y: 0.22),
      z: 2
    ),
    group(.rightLeg, parent: .pelvis, pivot: CGPoint(x: 0.57, y: 0.66), z: 3),
    art(
      .rightLegArt,
      parent: .rightLeg,
      atlas: .v5Body,
      pixels: (387, 693, 112, 211, 1_254, 1_254),
      frame: CGRect(x: 127, y: 178, width: 29, height: 55),
      pivot: CGPoint(x: 0.5, y: 0.12),
      z: 1
    ),
    art(
      .rightFoot,
      parent: .rightLeg,
      atlas: .v5Body,
      pixels: (356, 994, 155, 158, 1_254, 1_254),
      frame: CGRect(x: 128, y: 210, width: 45, height: 43),
      pivot: CGPoint(x: 0.44, y: 0.22),
      z: 2
    ),
    group(.leftArm, parent: .body, pivot: CGPoint(x: 0.383, y: 0.465), z: 2),
    art(
      .leftUpperArmArt,
      parent: .leftArm,
      atlas: .v5Body,
      pixels: (698, 78, 136, 253, 1_254, 1_254),
      frame: CGRect(x: 80, y: 119, width: 24, height: 40),
      pivot: CGPoint(x: 0.5, y: 0.08),
      z: 1
    ),
    group(
      .leftForearm,
      parent: .leftArm,
      pivot: CGPoint(x: 0.363, y: 0.586),
      z: 2
    ),
    art(
      .leftForearmArt,
      parent: .leftForearm,
      atlas: .v5Body,
      pixels: (109, 410, 109, 216, 1_254, 1_254),
      frame: CGRect(x: 80, y: 150, width: 20, height: 34),
      pivot: CGPoint(x: 0.72, y: 0.22),
      z: 1
    ),
    group(.leftPaw, parent: .leftForearm, pivot: CGPoint(x: 0.352, y: 0.688), z: 3),
    art(
      .leftPawArt,
      parent: .leftPaw,
      atlas: .v5Body,
      pixels: (686, 437, 136, 181, 1_254, 1_254),
      frame: CGRect(x: 75, y: 176, width: 30, height: 40),
      pivot: CGPoint(x: 0.5, y: 0.14),
      z: 1
    ),
    group(.rightArm, parent: .body, pivot: CGPoint(x: 0.617, y: 0.465), z: 2),
    art(
      .rightUpperArmArt,
      parent: .rightArm,
      atlas: .v5Body,
      pixels: (993, 78, 137, 253, 1_254, 1_254),
      frame: CGRect(x: 152, y: 119, width: 24, height: 40),
      pivot: CGPoint(x: 0.5, y: 0.08),
      z: 1
    ),
    group(
      .rightForearm,
      parent: .rightArm,
      pivot: CGPoint(x: 0.660, y: 0.586),
      z: 2
    ),
    art(
      .rightForearmArt,
      parent: .rightForearm,
      atlas: .v5Body,
      pixels: (419, 410, 110, 216, 1_254, 1_254),
      frame: CGRect(x: 163, y: 150, width: 20, height: 34),
      pivot: CGPoint(x: 0.28, y: 0.22),
      z: 1
    ),
    group(.rightPaw, parent: .rightForearm, pivot: CGPoint(x: 0.680, y: 0.688), z: 3),
    art(
      .rightPawArt,
      parent: .rightPaw,
      atlas: .v5Body,
      pixels: (989, 437, 136, 181, 1_254, 1_254),
      frame: CGRect(x: 159, y: 176, width: 30, height: 40),
      pivot: CGPoint(x: 0.5, y: 0.14),
      z: 1
    ),
    group(
      .waveArm,
      parent: .body,
      pivot: CGPoint(x: 0.61, y: 0.485),
      z: 7,
      opacity: 0
    ),
    art(
      .waveForearm,
      parent: .waveArm,
      atlas: .v5Body,
      pixels: (993, 78, 137, 253, 1_254, 1_254),
      frame: CGRect(x: 151, y: 67, width: 28, height: 52),
      pivot: CGPoint(x: 0.5, y: 0.08),
      z: 1
    ),
    art(
      .wavePaw,
      parent: .waveArm,
      atlas: .v5ExpressionPaw,
      pixels: (394, 652, 151, 207, 1_254, 1_254),
      frame: CGRect(x: 144, y: 43, width: 45, height: 62),
      pivot: CGPoint(x: 0.5, y: 0.88),
      z: 2
    ),
    group(.head, parent: .root, pivot: CGPoint(x: 0.5, y: 0.575), z: 10),
    group(.leftEar, parent: .head, pivot: CGPoint(x: 0.38, y: 0.34), z: 1),
    art(
      .leftEarArt,
      parent: .leftEar,
      atlas: .v5Head,
      pixels: (420, 86, 167, 228, 1_254, 1_254),
      frame: CGRect(x: 57, y: 10, width: 68, height: 93),
      pivot: CGPoint(x: 0.58, y: 0.92),
      z: 1
    ),
    art(
      .leftEarInner,
      parent: .leftEar,
      atlas: .v5Head,
      pixels: (110, 430, 130, 220, 1_254, 1_254),
      frame: CGRect(x: 76, y: 29, width: 31, height: 52),
      pivot: CGPoint(x: 0.5, y: 0.88),
      z: 2
    ),
    group(.rightEar, parent: .head, pivot: CGPoint(x: 0.62, y: 0.34), z: 2),
    art(
      .rightEarArt,
      parent: .rightEar,
      atlas: .v5Head,
      pixels: (709, 87, 164, 227, 1_254, 1_254),
      frame: CGRect(x: 131, y: 9, width: 68, height: 94),
      pivot: CGPoint(x: 0.42, y: 0.92),
      z: 1
    ),
    art(
      .rightEarInner,
      parent: .rightEar,
      atlas: .v5Head,
      pixels: (398, 430, 122, 220, 1_254, 1_254),
      frame: CGRect(x: 149, y: 29, width: 29, height: 52),
      pivot: CGPoint(x: 0.5, y: 0.88),
      z: 2
    ),
    art(
      .headBase,
      parent: .head,
      atlas: .v5Head,
      pixels: (57, 101, 297, 213, 1_254, 1_254),
      frame: CGRect(x: 49, y: 53, width: 158, height: 113),
      pivot: CGPoint(x: 0.5, y: 0.82),
      z: 3
    ),
    art(
      .hairTuft,
      parent: .head,
      atlas: .v5Head,
      pixels: (1_020, 147, 141, 133, 1_254, 1_254),
      frame: CGRect(x: 104, y: 32, width: 48, height: 45),
      pivot: CGPoint(x: 0.5, y: 0.82),
      z: 4
    ),
    art(
      .muzzle,
      parent: .head,
      atlas: .v5Head,
      pixels: (314, 1_015, 308, 140, 1_254, 1_254),
      frame: CGRect(x: 81, y: 128, width: 96, height: 44),
      pivot: CGPoint(x: 0.5, y: 0.5),
      z: 5
    ),
    art(
      .nose,
      parent: .head,
      atlas: .v5Head,
      pixels: (91, 1_021, 110, 81, 1_254, 1_254),
      frame: CGRect(x: 116, y: 127, width: 25, height: 18),
      pivot: CGPoint(x: 0.5, y: 0.5),
      z: 6
    ),
    group(.eyes, parent: .head, pivot: CGPoint(x: 0.5, y: 0.5), z: 7),
    art(
      .leftEye,
      parent: .eyes,
      atlas: .v5FaceDynamics,
      pixels: (104, 107, 137, 177, 1_254, 1_254),
      frame: CGRect(x: 91, y: 98, width: 39, height: 50),
      pivot: CGPoint(x: 0.5, y: 0.5),
      z: 1
    ),
    art(
      .rightEye,
      parent: .eyes,
      atlas: .v5FaceDynamics,
      pixels: (407, 107, 136, 176, 1_254, 1_254),
      frame: CGRect(x: 128, y: 98, width: 39, height: 50),
      pivot: CGPoint(x: 0.5, y: 0.5),
      z: 2
    ),
    art(
      .leftPupil,
      parent: .eyes,
      atlas: .v5FaceDynamics,
      pixels: (716, 102, 109, 176, 1_254, 1_254),
      frame: CGRect(x: 104, y: 108, width: 15, height: 24),
      pivot: CGPoint(x: 0.5, y: 0.5),
      z: 3
    ),
    art(
      .rightPupil,
      parent: .eyes,
      atlas: .v5FaceDynamics,
      pixels: (1_020, 101, 110, 177, 1_254, 1_254),
      frame: CGRect(x: 141, y: 108, width: 15, height: 24),
      pivot: CGPoint(x: 0.5, y: 0.5),
      z: 4
    ),
    art(
      .leftLid,
      parent: .eyes,
      atlas: .v5FaceDynamics,
      pixels: (60, 421, 196, 105, 1_254, 1_254),
      frame: CGRect(x: 89, y: 96, width: 43, height: 23),
      pivot: CGPoint(x: 0.5, y: 0.08),
      z: 5,
      opacity: 0
    ),
    art(
      .rightLid,
      parent: .eyes,
      atlas: .v5FaceDynamics,
      pixels: (377, 421, 195, 105, 1_254, 1_254),
      frame: CGRect(x: 127, y: 96, width: 43, height: 23),
      pivot: CGPoint(x: 0.5, y: 0.08),
      z: 6,
      opacity: 0
    ),
    art(
      .leftLowerLid,
      parent: .eyes,
      atlas: .v5FaceDynamics,
      pixels: (656, 462, 192, 96, 1_254, 1_254),
      frame: CGRect(x: 89, y: 126, width: 43, height: 22),
      pivot: CGPoint(x: 0.5, y: 0.92),
      z: 7,
      opacity: 0
    ),
    art(
      .rightLowerLid,
      parent: .eyes,
      atlas: .v5FaceDynamics,
      pixels: (984, 462, 190, 96, 1_254, 1_254),
      frame: CGRect(x: 127, y: 126, width: 43, height: 22),
      pivot: CGPoint(x: 0.5, y: 0.92),
      z: 8,
      opacity: 0
    ),
    group(
      .closedEyes,
      parent: .head,
      pivot: CGPoint(x: 0.5, y: 0.5),
      z: 11,
      opacity: 0
    ),
    art(
      .leftClosedEye,
      parent: .closedEyes,
      atlas: .v5FaceDynamics,
      pixels: (69, 741, 176, 62, 1_254, 1_254),
      frame: CGRect(x: 92, y: 120, width: 37, height: 13),
      pivot: CGPoint(x: 0.5, y: 0.5),
      z: 1
    ),
    art(
      .rightClosedEye,
      parent: .closedEyes,
      atlas: .v5FaceDynamics,
      pixels: (378, 741, 177, 62, 1_254, 1_254),
      frame: CGRect(x: 129, y: 120, width: 37, height: 13),
      pivot: CGPoint(x: 0.5, y: 0.5),
      z: 2
    ),
    art(
      .neutralMouth,
      parent: .head,
      atlas: .v5ExpressionPaw,
      pixels: (94, 166, 131, 17, 1_254, 1_254),
      frame: CGRect(x: 109, y: 148, width: 40, height: 6),
      pivot: CGPoint(x: 0.5, y: 0.5),
      z: 12,
      opacity: 0
    ),
    art(
      .happyMouth,
      parent: .head,
      atlas: .v5ExpressionPaw,
      pixels: (388, 157, 174, 44, 1_254, 1_254),
      frame: CGRect(x: 105, y: 146, width: 49, height: 13),
      pivot: CGPoint(x: 0.5, y: 0.5),
      z: 13
    ),
    art(
      .openMouth,
      parent: .head,
      atlas: .v5ExpressionPaw,
      pixels: (702, 141, 158, 104, 1_254, 1_254),
      frame: CGRect(x: 108, y: 139, width: 44, height: 29),
      pivot: CGPoint(x: 0.5, y: 0.5),
      z: 14,
      opacity: 0
    ),
    art(
      .laughMouth,
      parent: .head,
      atlas: .v5ExpressionPaw,
      pixels: (68, 407, 184, 108, 1_254, 1_254),
      frame: CGRect(x: 104, y: 140, width: 51, height: 30),
      pivot: CGPoint(x: 0.5, y: 0.5),
      z: 15,
      opacity: 0
    ),
    art(
      .grinMouth,
      parent: .head,
      atlas: .v5ExpressionPaw,
      pixels: (999, 130, 178, 121, 1_254, 1_254),
      frame: CGRect(x: 105, y: 137, width: 49, height: 33),
      pivot: CGPoint(x: 0.5, y: 0.5),
      z: 16,
      opacity: 0
    ),
    art(
      .surpriseMouth,
      parent: .head,
      atlas: .v5ExpressionPaw,
      pixels: (439, 427, 59, 72, 1_254, 1_254),
      frame: CGRect(x: 118, y: 142, width: 21, height: 26),
      pivot: CGPoint(x: 0.5, y: 0.5),
      z: 17,
      opacity: 0
    ),
    art(
      .poutMouth,
      parent: .head,
      atlas: .v5ExpressionPaw,
      pixels: (747, 447, 59, 22, 1_254, 1_254),
      frame: CGRect(x: 119, y: 148, width: 20, height: 8),
      pivot: CGPoint(x: 0.5, y: 0.5),
      z: 18,
      opacity: 0
    ),
    art(
      .yawnMouth,
      parent: .head,
      atlas: .v5ExpressionPaw,
      pixels: (1_039, 383, 94, 147, 1_254, 1_254),
      frame: CGRect(x: 117, y: 139, width: 23, height: 36),
      pivot: CGPoint(x: 0.5, y: 0.5),
      z: 19,
      opacity: 0
    ),
    group(
      .neutralBrows,
      parent: .head,
      pivot: CGPoint(x: 0.5, y: 0.5),
      z: 9
    ),
    art(
      .leftBrow,
      parent: .neutralBrows,
      atlas: .v5FaceDynamics,
      pixels: (70, 1_002, 169, 99, 1_254, 1_254),
      frame: CGRect(x: 98, y: 90, width: 26, height: 12),
      pivot: CGPoint(x: 0.5, y: 0.5),
      z: 1,
      opacity: 0.68
    ),
    art(
      .rightBrow,
      parent: .neutralBrows,
      atlas: .v5FaceDynamics,
      pixels: (383, 1_002, 170, 99, 1_254, 1_254),
      frame: CGRect(x: 134, y: 90, width: 26, height: 12),
      pivot: CGPoint(x: 0.5, y: 0.5),
      z: 2,
      opacity: 0.68
    ),
    group(
      .curiousBrows,
      parent: .head,
      pivot: CGPoint(x: 0.5, y: 0.5),
      z: 9,
      opacity: 0
    ),
    art(
      .curiousLeftBrow,
      parent: .curiousBrows,
      atlas: .v5FaceDynamics,
      pixels: (676, 988, 157, 112, 1_254, 1_254),
      frame: CGRect(x: 97, y: 85, width: 27, height: 15),
      pivot: CGPoint(x: 0.5, y: 0.5),
      z: 1,
      opacity: 0.70
    ),
    art(
      .curiousRightBrow,
      parent: .curiousBrows,
      atlas: .v5FaceDynamics,
      pixels: (1_013, 988, 154, 111, 1_254, 1_254),
      frame: CGRect(x: 134, y: 85, width: 27, height: 15),
      pivot: CGPoint(x: 0.5, y: 0.5),
      z: 2,
      opacity: 0.70
    ),
    // Most story props meet the right paw near this point. Rotating the
    // full-canvas prop layer around the grip removes the old floating,
    // compass-like orbit around the centre of the character.
    group(.prop, parent: .root, pivot: CGPoint(x: 0.64, y: 0.58), z: 20),
    group(.accentA, parent: .root, pivot: CGPoint(x: 0.5, y: 0.5), z: 21),
    group(.accentB, parent: .root, pivot: CGPoint(x: 0.5, y: 0.5), z: 22),
  ]

  private static func makeScene(_ id: NexiSceneID) -> NexiSceneDefinition {
    let expression: NexiExpression
    let prop: NexiPropKind
    switch id {
    case .emptyInbox, .emptyConversation:
      expression = .happy
      prop = .paperPlane
    case .emptyArchive:
      expression = .sleepy
      prop = .sleep
    case .emptySearch, .emptyRecentSearch:
      expression = .curious
      prop = .magnifier
    case .emptyCalls, .noMissedCalls:
      expression = id == .emptyCalls ? .curious : .happy
      prop = .phone
    case .emptySavedMessages:
      expression = .happy
      prop = .note
    case .emptyContacts, .emptyCommunities:
      expression = .happy
      prop = .chatBubbles
    }

    return NexiSceneDefinition(
      id: id,
      expression: expression,
      prop: prop,
      intro: intro(id),
      ambient: ambient(id),
      moments: [
        NexiWeightedClip(
          clip: primaryIdle(id, prop: prop),
          weight: 34
        ),
        NexiWeightedClip(
          clip: secondaryIdle(id),
          weight: 27
        ),
        NexiWeightedClip(
          clip: joyfulBounce(id, prop: prop),
          weight: 21
        ),
        NexiWeightedClip(
          clip: friendlyWave(id),
          weight: 18
        ),
      ]
    )
  }

  private static func intro(_ id: NexiSceneID) -> NexiClipDefinition {
    clip(
      "\(id.rawValue).intro",
      duration: 0.78,
      transforms: [
        track(
          .root,
          [
            frame(0, .offset(y: 14, scaleX: 0.86, scaleY: 0.86), .easeOut),
            frame(0.58, .offset(y: -2.5, scaleX: 1.035, scaleY: 1.035), .spring),
            frame(0.82, .offset(y: 0.8, scaleX: 0.992, scaleY: 0.992), .easeInOut),
            frame(1, .identity, .easeInOut),
          ]),
        track(
          .head,
          [
            frame(0, .offset(y: 3, rotation: -5), .easeOut),
            frame(0.62, .offset(y: -1, rotation: 2.2), .spring),
            frame(1, .identity, .easeInOut),
          ]),
        track(
          .leftEar,
          [
            frame(0, .offset(rotation: -9), .easeOut),
            frame(0.66, .offset(rotation: 4), .spring),
            frame(1, .identity, .easeInOut),
          ]),
        track(
          .rightEar,
          [
            frame(0, .offset(rotation: 8), .easeOut),
            frame(0.7, .offset(rotation: -3.5), .spring),
            frame(1, .identity, .easeInOut),
          ]),
        track(
          .tail,
          [
            frame(0, .offset(rotation: -12, scaleX: 0.94, scaleY: 0.96), .easeOut),
            frame(0.72, .offset(rotation: 5), .spring),
            frame(1, .identity, .easeInOut),
          ]),
      ]
    )
  }

  private static func ambient(_ id: NexiSceneID) -> NexiClipDefinition {
    let sleepy = id == .emptyArchive
    let duration: TimeInterval
    let tailAmplitude: Double
    let bodyTravel: Double
    let headTravel: Double
    let earAmplitude: Double
    switch id {
    case .emptyArchive:
      duration = 4.8
      tailAmplitude = 1.7
      bodyTravel = 0.65
      headTravel = 0.9
      earAmplitude = 0.55
    case .emptyCalls, .noMissedCalls:
      duration = 3.15
      tailAmplitude = 6.2
      bodyTravel = 1.1
      headTravel = 1.55
      earAmplitude = 1.65
    case .emptyContacts, .emptyCommunities:
      duration = 3.25
      tailAmplitude = 6.8
      bodyTravel = 1.2
      headTravel = 1.4
      earAmplitude = 1.5
    case .emptySearch, .emptyRecentSearch:
      duration = 3.65
      tailAmplitude = 4.5
      bodyTravel = 0.95
      headTravel = 1.45
      earAmplitude = 1.95
    case .emptyInbox, .emptyConversation, .emptySavedMessages:
      duration = 3.4
      tailAmplitude = 5.7
      bodyTravel = 1.05
      headTravel = 1.35
      earAmplitude = 1.3
    }
    return clip(
      "\(id.rawValue).ambient",
      duration: duration,
      loop: .forever,
      transforms: [
        track(
          .body,
          [
            frame(0, .identity, .easeInOut),
            frame(
              0.5,
              .offset(
                y: bodyTravel,
                scaleX: sleepy ? 0.996 : 0.991,
                scaleY: sleepy ? 1.008 : 1.016
              ), .easeInOut),
            frame(1, .identity, .easeInOut),
          ]),
        track(
          .torso,
          [
            frame(0, .offset(y: 0.1, scaleX: 1.004, scaleY: 0.994), .easeInOut),
            frame(
              0.46,
              .offset(
                y: bodyTravel * 0.58,
                scaleX: sleepy ? 0.998 : 0.988,
                scaleY: sleepy ? 1.010 : 1.022
              ), .easeInOut),
            frame(1, .offset(y: 0.1, scaleX: 1.004, scaleY: 0.994), .easeInOut),
          ]),
        track(
          .pelvis,
          [
            frame(0, .offset(y: 0.12, rotation: 0.22), .easeInOut),
            frame(0.53, .offset(y: bodyTravel * 0.34, rotation: -0.24), .easeInOut),
            frame(1, .offset(y: 0.12, rotation: 0.22), .easeInOut),
          ]),
        track(
          .head,
          [
            frame(0, .offset(y: 0.15, rotation: -headTravel * 0.42), .easeInOut),
            frame(0.5, .offset(y: headTravel, rotation: headTravel * 0.48), .easeInOut),
            frame(1, .offset(y: 0.15, rotation: -headTravel * 0.42), .easeInOut),
          ]),
        track(
          .tail,
          [
            frame(0, .offset(rotation: -tailAmplitude), .easeInOut),
            frame(0.5, .offset(rotation: tailAmplitude), .easeInOut),
            frame(1, .offset(rotation: -tailAmplitude), .easeInOut),
          ]),
        track(
          .tailTip,
          [
            frame(0, .offset(rotation: tailAmplitude * 0.72), .easeInOut),
            frame(0.31, .offset(rotation: -tailAmplitude * 0.38), .easeInOut),
            frame(0.66, .offset(rotation: -tailAmplitude * 0.82), .easeInOut),
            frame(1, .offset(rotation: tailAmplitude * 0.72), .easeInOut),
          ]),
        track(
          .leftEar,
          [
            frame(0, .offset(rotation: -earAmplitude), .easeInOut),
            frame(0.55, .offset(rotation: earAmplitude), .easeInOut),
            frame(1, .offset(rotation: -earAmplitude), .easeInOut),
          ]),
        track(
          .rightEar,
          [
            frame(0, .offset(rotation: earAmplitude * 0.92), .easeInOut),
            frame(0.47, .offset(rotation: -earAmplitude * 0.94), .easeInOut),
            frame(1, .offset(rotation: earAmplitude * 0.92), .easeInOut),
          ]),
        track(
          .hairTuft,
          [
            frame(0, .offset(rotation: -earAmplitude * 0.24), .easeInOut),
            frame(0.58, .offset(y: -0.32, rotation: earAmplitude * 0.30), .easeInOut),
            frame(1, .offset(rotation: -earAmplitude * 0.24), .easeInOut),
          ]),
        track(
          .leftForearm,
          [
            frame(0, .offset(rotation: -0.55), .easeInOut),
            frame(0.57, .offset(rotation: 0.42), .easeInOut),
            frame(1, .offset(rotation: -0.55), .easeInOut),
          ]),
        track(
          .rightForearm,
          [
            frame(0, .offset(rotation: 0.42), .easeInOut),
            frame(0.43, .offset(rotation: -0.58), .easeInOut),
            frame(1, .offset(rotation: 0.42), .easeInOut),
          ]),
        track(
          .leftPaw,
          [
            frame(0, .offset(rotation: 0.34), .easeInOut),
            frame(0.62, .offset(rotation: -0.38), .easeInOut),
            frame(1, .offset(rotation: 0.34), .easeInOut),
          ]),
        track(
          .rightPaw,
          [
            frame(0, .offset(rotation: -0.30), .easeInOut),
            frame(0.38, .offset(rotation: 0.40), .easeInOut),
            frame(1, .offset(rotation: -0.30), .easeInOut),
          ]),
      ]
    )
  }

  private static func primaryIdle(
    _ id: NexiSceneID,
    prop: NexiPropKind
  ) -> NexiClipDefinition {
    switch prop {
    case .paperPlane:
      return propSweep(
        id: "\(id.rawValue).watchPlane",
        rotation: -18...16,
        headRotation: -4...5
      )
    case .phone:
      return phoneCheck(id)
    case .magnifier:
      return magnifierScan(id)
    case .sleep:
      return sleepyDream(id)
    case .note:
      return noteRead(id)
    case .chatBubbles:
      return connectBubbles(id)
    case .archiveBox:
      return sleepyDream(id)
    case .map, .telescope, .footprints, .idea:
      return magnifierScan(id)
    case .photoFrame, .wateringCan, .chatPlant,
      .star, .constellation:
      return connectBubbles(id)
    case .none:
      return secondaryIdle(id)
    }
  }

  private static func secondaryIdle(_ id: NexiSceneID) -> NexiClipDefinition {
    clip(
      "\(id.rawValue).earCuriosity",
      duration: 1.35,
      transforms: [
        track(
          .head,
          [
            frame(0, .identity, .easeInOut),
            frame(0.22, .offset(x: -1, y: 0.5, rotation: -2.4), .easeOut),
            frame(0.48, .offset(x: 1, y: -0.4, rotation: 1.8), .spring),
            frame(0.72, .offset(rotation: -0.7), .easeInOut),
            frame(1, .identity, .easeInOut),
          ]),
        track(
          .eyes,
          [
            frame(0, .identity, .easeInOut),
            frame(0.26, .offset(x: -2.2, y: 0.5), .easeOut),
            frame(0.52, .offset(x: 2.0, y: -0.25), .easeInOut),
            frame(1, .identity, .easeInOut),
          ]),
        track(
          .leftEar,
          [
            frame(0, .identity, .easeInOut),
            frame(0.18, .offset(rotation: -8), .spring),
            frame(0.36, .offset(rotation: 3), .spring),
            frame(0.58, .offset(rotation: -2), .easeInOut),
            frame(1, .identity, .easeInOut),
          ]),
        track(
          .rightEar,
          [
            frame(0, .identity, .easeInOut),
            frame(0.30, .offset(rotation: 5), .spring),
            frame(0.54, .offset(rotation: -2), .spring),
            frame(1, .identity, .easeInOut),
          ]),
        track(
          .tail,
          [
            frame(0, .identity, .easeInOut),
            frame(0.38, .offset(rotation: 8), .easeOut),
            frame(0.68, .offset(rotation: -4), .spring),
            frame(1, .identity, .easeInOut),
          ]),
      ]
    )
  }

  private static func joyfulBounce(
    _ id: NexiSceneID,
    prop: NexiPropKind
  ) -> NexiClipDefinition {
    var transforms = [
      track(
        .root,
        [
          frame(0, .identity, .easeInOut),
          frame(0.13, .offset(y: 4, scaleX: 1.035, scaleY: 0.94), .easeOut),
          frame(0.42, .offset(y: -10, scaleX: 0.97, scaleY: 1.06), .spring),
          frame(0.61, .offset(y: 1.5, scaleX: 1.018, scaleY: 0.982), .spring),
          frame(0.80, .offset(y: -1, scaleX: 0.995, scaleY: 1.008), .easeInOut),
          frame(1, .identity, .easeInOut),
        ]),
      track(
        .head,
        [
          frame(0, .identity, .easeInOut),
          frame(0.18, .offset(y: 2, rotation: -2), .easeOut),
          frame(0.48, .offset(y: -2.5, rotation: 3), .spring),
          frame(0.74, .offset(rotation: -1), .spring),
          frame(1, .identity, .easeInOut),
        ]),
      track(
        .leftEar,
        [
          frame(0, .identity, .easeInOut),
          frame(0.45, .offset(rotation: -8), .spring),
          frame(0.68, .offset(rotation: 3), .spring),
          frame(1, .identity, .easeInOut),
        ]),
      track(
        .rightEar,
        [
          frame(0, .identity, .easeInOut),
          frame(0.48, .offset(rotation: 7), .spring),
          frame(0.72, .offset(rotation: -2.5), .spring),
          frame(1, .identity, .easeInOut),
        ]),
      track(
        .tail,
        [
          frame(0, .identity, .easeInOut),
          frame(0.30, .offset(rotation: -8), .easeOut),
          frame(0.57, .offset(rotation: 14), .spring),
          frame(0.80, .offset(rotation: -5), .spring),
          frame(1, .identity, .easeInOut),
        ]),
    ]
    var opacity: [NexiOpacityTrack] = []
    if prop != .none {
      transforms.append(
        track(
          .prop,
          [
            frame(0, .offset(y: 8, rotation: -8, scaleX: 0.72, scaleY: 0.72), .easeOut),
            frame(0.44, .offset(y: -7, rotation: 4, scaleX: 1.08, scaleY: 1.08), .spring),
            frame(0.78, .offset(y: -2, rotation: -2, scaleX: 0.98, scaleY: 0.98), .spring),
            frame(1, .identity, .easeInOut),
          ]))
      opacity.append(
        opacityTrack(
          .prop,
          [
            opacityFrame(0, 0, .easeOut),
            opacityFrame(0.14, 1, .easeOut),
            opacityFrame(0.82, 1, .easeInOut),
            opacityFrame(1, 0, .easeInOut),
          ]))
    }
    return clip(
      "\(id.rawValue).joyfulBounce",
      duration: 0.96,
      transforms: transforms,
      opacity: opacity
    )
  }

  private static func friendlyWave(_ id: NexiSceneID) -> NexiClipDefinition {
    clip(
      "\(id.rawValue).friendlyWave",
      duration: 1.12,
      transforms: [
        track(
          .body,
          [
            frame(0, .identity, .easeInOut),
            frame(0.18, .offset(x: -1.5, rotation: -1.5), .easeOut),
            frame(0.48, .offset(x: 1, rotation: 1), .spring),
            frame(1, .identity, .easeInOut),
          ]),
        track(
          .head,
          [
            frame(0, .identity, .easeInOut),
            frame(0.24, .offset(x: -1, rotation: -3), .easeOut),
            frame(0.55, .offset(x: 1, rotation: 2), .spring),
            frame(1, .identity, .easeInOut),
          ]),
        track(
          .waveArm,
          [
            frame(0, .offset(rotation: -20, scaleX: 0.9, scaleY: 0.9), .easeOut),
            frame(0.22, .offset(rotation: 8), .spring),
            frame(0.40, .offset(rotation: -12), .easeInOut),
            frame(0.58, .offset(rotation: 10), .spring),
            frame(0.76, .offset(rotation: -8), .spring),
            frame(1, .offset(rotation: -18, scaleX: 0.92, scaleY: 0.92), .easeInOut),
          ]),
        track(
          .tail,
          [
            frame(0, .identity, .easeInOut),
            frame(0.35, .offset(rotation: 11), .easeOut),
            frame(0.68, .offset(rotation: -5), .spring),
            frame(1, .identity, .easeInOut),
          ]),
      ],
      opacity: [
        opacityTrack(
          .rightArm,
          [
            opacityFrame(0, 1, .linear),
            opacityFrame(0.12, 0, .easeOut),
            opacityFrame(0.88, 0, .linear),
            opacityFrame(1, 1, .easeInOut),
          ]),
        opacityTrack(
          .waveArm,
          [
            opacityFrame(0, 0, .linear),
            opacityFrame(0.12, 1, .easeOut),
            opacityFrame(0.88, 1, .linear),
            opacityFrame(1, 0, .easeInOut),
          ]),
      ]
    )
  }

  private static func propSweep(
    id: String,
    rotation: ClosedRange<Double>,
    headRotation: ClosedRange<Double>
  ) -> NexiClipDefinition {
    clip(
      id,
      duration: 1.75,
      transforms: [
        track(
          .prop,
          [
            frame(
              0, .offset(x: -58, y: 18, rotation: rotation.lowerBound, scaleX: 0.72, scaleY: 0.72),
              .easeOut),
            frame(0.38, .offset(x: -15, y: -10, rotation: -5, scaleX: 1, scaleY: 1), .easeInOut),
            frame(
              0.67, .offset(x: 19, y: -16, rotation: 5, scaleX: 1.04, scaleY: 1.04), .easeInOut),
            frame(
              1, .offset(x: 62, y: -30, rotation: rotation.upperBound, scaleX: 0.78, scaleY: 0.78),
              .easeInOut),
          ]),
        track(
          .head,
          [
            frame(0, .offset(rotation: headRotation.lowerBound), .easeOut),
            frame(0.5, .offset(y: -1, rotation: 0), .easeInOut),
            frame(0.82, .offset(rotation: headRotation.upperBound), .easeInOut),
            frame(1, .identity, .easeInOut),
          ]),
        track(
          .eyes,
          [
            frame(0, .offset(x: -2.5, y: 1), .easeOut),
            frame(0.5, .offset(y: -1), .easeInOut),
            frame(0.82, .offset(x: 2.7, y: -1), .easeInOut),
            frame(1, .identity, .easeInOut),
          ]),
        track(
          .tail,
          [
            frame(0, .offset(rotation: -5), .easeInOut),
            frame(0.58, .offset(rotation: 8), .easeInOut),
            frame(1, .identity, .easeInOut),
          ]),
      ],
      opacity: [
        opacityTrack(
          .prop,
          [
            opacityFrame(0, 0, .easeOut),
            opacityFrame(0.12, 1, .easeOut),
            opacityFrame(0.86, 1, .linear),
            opacityFrame(1, 0, .easeInOut),
          ])
      ]
    )
  }

  private static func phoneCheck(_ id: NexiSceneID) -> NexiClipDefinition {
    clip(
      "\(id.rawValue).phoneCheck",
      duration: 1.55,
      transforms: [
        track(
          .prop,
          [
            frame(0, .offset(y: 10, rotation: -8, scaleX: 0.8, scaleY: 0.8), .easeOut),
            frame(0.22, .offset(y: -2, rotation: 0), .spring),
            frame(0.34, .offset(rotation: -8), .linear),
            frame(0.42, .offset(rotation: 8), .linear),
            frame(0.50, .offset(rotation: -6), .linear),
            frame(0.58, .offset(rotation: 5), .linear),
            frame(0.72, .identity, .spring),
            frame(1, .identity, .easeInOut),
          ]),
        track(
          .head,
          [
            frame(0, .identity, .easeInOut),
            frame(0.30, .offset(x: 1, y: 1.5, rotation: 4), .easeOut),
            frame(0.64, .offset(y: 2, rotation: 6), .easeInOut),
            frame(1, .identity, .easeInOut),
          ]),
        track(
          .rightEar,
          [
            frame(0, .identity, .easeInOut),
            frame(0.32, .offset(rotation: 9), .spring),
            frame(0.48, .offset(rotation: -5), .spring),
            frame(0.66, .offset(rotation: 3), .spring),
            frame(1, .identity, .easeInOut),
          ]),
        track(
          .rightArm,
          [
            frame(0, .identity, .easeInOut),
            frame(0.24, .offset(x: 5, y: -8, rotation: -22), .spring),
            frame(0.70, .offset(x: 4, y: -7, rotation: -19), .easeInOut),
            frame(1, .identity, .easeInOut),
          ]),
        track(
          .eyes,
          [
            frame(0, .identity, .easeInOut),
            frame(0.28, .offset(x: 2.2, y: 0.8), .easeOut),
            frame(0.68, .offset(x: 2.6, y: 0.3), .easeInOut),
            frame(1, .identity, .easeInOut),
          ]),
      ],
      opacity: [
        opacityTrack(
          .prop,
          [
            opacityFrame(0, 0, .easeOut),
            opacityFrame(0.14, 1, .easeOut),
            opacityFrame(0.84, 1, .linear),
            opacityFrame(1, 0, .easeInOut),
          ]),
        opacityTrack(
          .happyMouth,
          [
            opacityFrame(0, 1, .linear),
            opacityFrame(0.30, 1, .easeOut),
            opacityFrame(0.38, 0, .easeOut),
            opacityFrame(0.64, 0, .linear),
            opacityFrame(0.76, 1, .easeInOut),
            opacityFrame(1, 1, .linear),
          ]),
        opacityTrack(
          .surpriseMouth,
          [
            opacityFrame(0, 0, .linear),
            opacityFrame(0.30, 0, .easeOut),
            opacityFrame(0.38, 1, .easeOut),
            opacityFrame(0.64, 1, .linear),
            opacityFrame(0.76, 0, .easeInOut),
            opacityFrame(1, 0, .linear),
          ]),
      ]
    )
  }

  private static func magnifierScan(
    _ id: NexiSceneID
  ) -> NexiClipDefinition {
    clip(
      "\(id.rawValue).magnifierScan",
      duration: 1.85,
      transforms: [
        track(
          .prop,
          [
            frame(0, .offset(x: -28, y: 7, rotation: -16, scaleX: 0.86, scaleY: 0.86), .easeOut),
            frame(0.28, .offset(x: -15, y: -8, rotation: -7), .easeInOut),
            frame(0.58, .offset(x: 16, y: -5, rotation: 8), .easeInOut),
            frame(0.82, .offset(x: 26, y: 4, rotation: 13), .easeInOut),
            frame(1, .offset(x: 18, y: 7, rotation: 9, scaleX: 0.9, scaleY: 0.9), .easeInOut),
          ]),
        track(
          .head,
          [
            frame(0, .offset(rotation: -5), .easeOut),
            frame(0.56, .offset(y: 1, rotation: 4.5), .easeInOut),
            frame(1, .identity, .easeInOut),
          ]),
        track(
          .eyes,
          [
            frame(0, .offset(x: -2.6, y: -0.5), .easeOut),
            frame(0.56, .offset(x: 2.7, y: 0.4), .easeInOut),
            frame(1, .identity, .easeInOut),
          ]),
      ],
      opacity: [
        opacityTrack(
          .prop,
          [
            opacityFrame(0, 0, .easeOut),
            opacityFrame(0.12, 1, .easeOut),
            opacityFrame(0.88, 1, .linear),
            opacityFrame(1, 0, .easeInOut),
          ])
      ]
    )
  }

  private static func sleepyDream(_ id: NexiSceneID) -> NexiClipDefinition {
    clip(
      "\(id.rawValue).sleepyDream",
      duration: 2.25,
      transforms: [
        track(
          .head,
          [
            frame(0, .offset(y: 1, rotation: -2), .easeInOut),
            frame(0.42, .offset(y: 4, rotation: 3), .easeInOut),
            frame(0.72, .offset(y: 2, rotation: -1), .easeInOut),
            frame(1, .identity, .easeInOut),
          ]),
        track(
          .prop,
          [
            frame(0, .offset(x: -4, y: 12, rotation: -7, scaleX: 0.7, scaleY: 0.7), .easeOut),
            frame(0.45, .offset(x: 4, y: -10, rotation: 4, scaleX: 1, scaleY: 1), .easeInOut),
            frame(1, .offset(x: 13, y: -27, rotation: 9, scaleX: 1.18, scaleY: 1.18), .easeInOut),
          ]),
      ],
      opacity: [
        opacityTrack(
          .prop,
          [
            opacityFrame(0, 0, .easeOut),
            opacityFrame(0.18, 0.8, .easeOut),
            opacityFrame(0.72, 0.65, .linear),
            opacityFrame(1, 0, .easeInOut),
          ])
      ]
    )
  }

  private static func noteRead(_ id: NexiSceneID) -> NexiClipDefinition {
    clip(
      "\(id.rawValue).noteRead",
      duration: 1.65,
      transforms: [
        track(
          .prop,
          [
            frame(0, .offset(y: 9, rotation: -6, scaleX: 0.82, scaleY: 0.82), .easeOut),
            frame(0.24, .offset(y: -2, rotation: 1), .spring),
            frame(0.72, .offset(y: -2, rotation: -1), .easeInOut),
            frame(1, .offset(y: 2, rotation: 3, scaleX: 0.9, scaleY: 0.9), .easeInOut),
          ]),
        track(
          .head,
          [
            frame(0, .identity, .easeInOut),
            frame(0.34, .offset(y: 2, rotation: 3), .easeOut),
            frame(0.58, .offset(y: 1, rotation: -1.4), .easeInOut),
            frame(0.80, .offset(y: 2, rotation: 2.2), .easeInOut),
            frame(1, .identity, .easeInOut),
          ]),
        track(
          .eyes,
          [
            frame(0, .offset(x: -1.8, y: 0.7), .easeOut),
            frame(0.38, .offset(x: 1.8, y: 0.7), .easeInOut),
            frame(0.66, .offset(x: -0.9, y: 0.9), .easeInOut),
            frame(1, .identity, .easeInOut),
          ]),
      ],
      opacity: [
        opacityTrack(
          .prop,
          [
            opacityFrame(0, 0, .easeOut),
            opacityFrame(0.14, 1, .easeOut),
            opacityFrame(0.88, 1, .linear),
            opacityFrame(1, 0, .easeInOut),
          ])
      ]
    )
  }

  private static func connectBubbles(
    _ id: NexiSceneID
  ) -> NexiClipDefinition {
    clip(
      "\(id.rawValue).connectBubbles",
      duration: 1.60,
      transforms: [
        track(
          .prop,
          [
            frame(0, .offset(y: 8, scaleX: 0.55, scaleY: 0.55), .easeOut),
            frame(0.36, .offset(x: -8, y: -4, rotation: -5, scaleX: 1, scaleY: 1), .spring),
            frame(0.68, .offset(x: 8, y: -4, rotation: 5, scaleX: 1.05, scaleY: 1.05), .spring),
            frame(1, .offset(y: 1, scaleX: 0.92, scaleY: 0.92), .easeInOut),
          ]),
        track(
          .head,
          [
            frame(0, .offset(rotation: -3), .easeOut),
            frame(0.50, .offset(rotation: 3), .easeInOut),
            frame(1, .identity, .easeInOut),
          ]),
        track(
          .eyes,
          [
            frame(0, .offset(x: -1.6), .easeOut),
            frame(0.50, .offset(x: 1.7, y: -0.3), .easeInOut),
            frame(1, .identity, .easeInOut),
          ]),
        track(
          .tail,
          [
            frame(0, .offset(rotation: -4), .easeInOut),
            frame(0.52, .offset(rotation: 10), .spring),
            frame(1, .identity, .easeInOut),
          ]),
      ],
      opacity: [
        opacityTrack(
          .prop,
          [
            opacityFrame(0, 0, .easeOut),
            opacityFrame(0.14, 1, .easeOut),
            opacityFrame(0.86, 1, .linear),
            opacityFrame(1, 0, .easeInOut),
          ])
      ]
    )
  }

  private static func clip(
    _ id: String,
    duration: TimeInterval,
    loop: NexiClipLoop = .once,
    transforms: [NexiTransformTrack],
    opacity: [NexiOpacityTrack] = []
  ) -> NexiClipDefinition {
    NexiClipDefinition(
      id: id,
      duration: duration,
      loop: loop,
      transformTracks: transforms,
      opacityTracks: opacity
    )
  }

  private static func track(
    _ node: NexiNodeID,
    _ keyframes: [NexiTransformKeyframe]
  ) -> NexiTransformTrack {
    NexiTransformTrack(node: node, keyframes: keyframes)
  }

  private static func frame(
    _ time: Double,
    _ value: NexiTransformValue,
    _ timing: NexiTiming
  ) -> NexiTransformKeyframe {
    NexiTransformKeyframe(time: time, value: value, timing: timing)
  }

  private static func opacityTrack(
    _ node: NexiNodeID,
    _ keyframes: [NexiOpacityKeyframe]
  ) -> NexiOpacityTrack {
    NexiOpacityTrack(node: node, keyframes: keyframes)
  }

  private static func opacityFrame(
    _ time: Double,
    _ value: Float,
    _ timing: NexiTiming
  ) -> NexiOpacityKeyframe {
    NexiOpacityKeyframe(time: time, value: value, timing: timing)
  }

  private static func group(
    _ id: NexiNodeID,
    parent: NexiNodeID?,
    pivot: CGPoint,
    z: Int,
    opacity: Float = 1
  ) -> NexiRigNodeDefinition {
    NexiRigNodeDefinition(
      id: id,
      parent: parent,
      atlas: nil,
      contentsRect: nil,
      frame: CGRect(origin: .zero, size: NexiRigDefinition.canvasSize),
      pivot: pivot,
      zIndex: z,
      baseOpacity: opacity
    )
  }

  private static func art(
    _ id: NexiNodeID,
    parent: NexiNodeID,
    atlas: NexiAtlasID,
    pixels: (
      x: Double,
      y: Double,
      width: Double,
      height: Double,
      atlasWidth: Double,
      atlasHeight: Double
    ),
    frame: CGRect,
    pivot: CGPoint,
    z: Int,
    opacity: Float = 1
  ) -> NexiRigNodeDefinition {
    NexiRigNodeDefinition(
      id: id,
      parent: parent,
      atlas: atlas,
      contentsRect: .pixels(
        x: pixels.x,
        y: pixels.y,
        width: pixels.width,
        height: pixels.height,
        atlasWidth: pixels.atlasWidth,
        atlasHeight: pixels.atlasHeight
      ),
      frame: frame,
      pivot: pivot,
      zIndex: z,
      baseOpacity: opacity
    )
  }
}
