import Foundation

/// A semantic gesture authored for one V4 story. The vocabulary deliberately
/// stays separate from clip IDs so animation code can reason about intent
/// instead of parsing localized storyboard cue text.
enum NexiStoryGestureV4: String, CaseIterable, Sendable {
  case alternatingEarRadar
  case doubleScentCheck
  case cheekPawPolish
  case fullBodyStretchShake
  case tailTipPounce
  case foldAndSend
  case trayPeekAndSneeze
  case greetingRehearsal
  case boomerangTailCatch
  case dustyLidSneeze
  case cardFileTailPress
  case tailPillowDoze
  case archiveStarReveal
  case magnifierScan
  case vanishingTrailSneak
  case questionMorphIdea
  case telescopeExtendRecoil
  case cleanCardReflection
  case thoughtBubbleRecall
  case oversizedMapPeek
  case ribbonSpinRecover
  case phoneEarSwap
  case phantomBuzzSearch
  case silentHelloVariants
  case phoneThreePointJuggle
  case screenCheckThumbsUp
  case ringWaveCatchCompress
  case miniatureHeroStance
  case threeBeatPhoneDance
  case typingBubbleRhythm
  case gentlePlaneLoft
  case whisperInflatePop
  case planeFullBodyLoop
  case bookmarkPagePress
  case starToNoteCatch
  case noteCascadeSort
  case secretWriteFoldLock
  case warmWavePractice
  case tokensHeartMerge
  case frameSelfCompose
  case paperFriendShoulderHop
  case bubbleOrbitalGather
  case chatSproutWater
  case bubbleTailConduct
  case constellationTailTrace
}

/// Broad physical intent used to tune weight transfer and secondary motion.
enum NexiStoryArchetypeV4: String, CaseIterable, Sendable {
  case listen
  case investigate
  case groom
  case stretch
  case chase
  case craft
  case rehearse
  case catchAndRecover
  case reveal
  case organize
  case rest
  case search
  case transform
  case clean
  case remember
  case navigate
  case communicate
  case juggle
  case verify
  case heroic
  case dance
  case preserve
  case protect
  case connect
  case nurture
  case conduct
  case create
}

/// Authored prop paths. Concrete stories intentionally have a semantic path
/// rather than sharing one generic entrance/exit animation.
enum NexiStoryPropTrajectoryV4: String, CaseIterable, Sendable {
  case none
  case sniffSparkle
  case foldFirstPlane
  case inboxTrayPeek
  case boomerangPlane
  case dustyArchiveBox
  case fileArchiveCard
  case dreamGlyphDrift
  case forgottenStarLift
  case lensSweep
  case clueFootprints
  case questionIdeaMorph
  case telescopeExtend
  case cleanCardWipe
  case memoryBubblePop
  case oversizedMapUnfold
  case rewindRibbonSpiral
  case phoneEarHandoff
  case phantomBuzz
  case helloPhone
  case phoneJuggle
  case caughtCheck
  case ringCatch
  case heroPhone
  case missedDance
  case typingBubble
  case gentlePlane
  case whisperBubble
  case planeLoop
  case bookmarkPress
  case saveStar
  case noteSort
  case littleSecret
  case friendshipMerge
  case photoFrame
  case paperFriend
  case bubbleOrbit
  case chatSprout
  case bubbleConduct
  case constellationTrace
}

/// One authored story beat before it is expanded into per-node transforms.
struct NexiStoryBeatMotionV4: Equatable, Sendable {
  let marker: NexiV4BeatMarker
  let normalizedTime: Double
  let intensity: Double
  let direction: Double
  let vertical: Double
  let rotationDegrees: Double
  let accentNode: NexiNodeID
}

/// A renderer-independent impulse for a single rig node and story beat.
struct NexiStoryNodeImpulseV4: Equatable, Sendable {
  let marker: NexiV4BeatMarker
  let normalizedTime: Double
  let multiplier: Double
  let x: Double
  let y: Double
  let rotationDegrees: Double
  let scaleDelta: Double
  let isAccent: Bool
}

/// A semantic prop keyframe. A clip compiler may append its own bind-pose
/// frame at time 1 after these five storyboard beats.
struct NexiStoryPropKeyframeV4: Equatable, Sendable {
  let marker: NexiV4BeatMarker
  let normalizedTime: Double
  let x: Double
  let y: Double
  let rotationDegrees: Double
  let scale: Double
  let opacity: Double
}

struct NexiStoryMotionDescriptorV4: Equatable, Sendable {
  let sceneID: NexiV4SceneID
  let gesture: NexiStoryGestureV4
  let archetype: NexiStoryArchetypeV4
  let propTrajectory: NexiStoryPropTrajectoryV4
  let beats: [NexiStoryBeatMotionV4]
  let propKeyframes: [NexiStoryPropKeyframeV4]

  /// A stable fingerprint of authored motion values. It deliberately omits
  /// `sceneID` and localized cue strings, so uniqueness must come from motion.
  let signature: String

  func impulses(for node: NexiNodeID) -> [NexiStoryNodeImpulseV4] {
    let response = NexiStoryMotionV4.nodeResponse(for: node)
    return beats.map { beat in
      let isAccent = beat.accentNode == node
      let accentBoost = isAccent ? 1.52 : 0.72
      let multiplier = beat.intensity * response.weight * accentBoost
      return NexiStoryNodeImpulseV4(
        marker: beat.marker,
        normalizedTime: beat.normalizedTime,
        multiplier: multiplier,
        x: beat.direction * response.horizontal * multiplier,
        y: beat.vertical * response.vertical * multiplier,
        rotationDegrees: beat.rotationDegrees * response.rotation * multiplier,
        scaleDelta: beat.intensity * response.scale * accentBoost,
        isAccent: isAccent
      )
    }
  }

  func beatMultiplier(
    for node: NexiNodeID,
    at marker: NexiV4BeatMarker
  ) -> Double {
    impulses(for: node).first { $0.marker == marker }?.multiplier ?? 0
  }

  var validationIssues: [String] {
    var issues: [String] = []
    let markers = beats.map(\.marker)
    if markers != NexiV4BeatMarker.standardOrder {
      issues.append("\(sceneID.rawValue) has an invalid beat marker order")
    }
    if beats.map(\.normalizedTime) != NexiStoryMotionV4.normalizedBeatTimes {
      issues.append("\(sceneID.rawValue) has invalid beat times")
    }
    if beats.contains(where: {
      !$0.intensity.isFinite || !(0...1.5).contains($0.intensity)
        || !$0.direction.isFinite || !$0.vertical.isFinite
        || !$0.rotationDegrees.isFinite
    }) {
      issues.append("\(sceneID.rawValue) contains a non-finite beat value")
    }
    if propTrajectory == .none {
      if !propKeyframes.isEmpty {
        issues.append("\(sceneID.rawValue) has frames for a missing prop")
      }
    } else {
      if propKeyframes.map(\.marker) != NexiV4BeatMarker.standardOrder {
        issues.append("\(sceneID.rawValue) has invalid prop beat markers")
      }
      if propKeyframes.map(\.normalizedTime)
        != NexiStoryMotionV4.normalizedBeatTimes
      {
        issues.append("\(sceneID.rawValue) has invalid prop times")
      }
      if propKeyframes.contains(where: {
        !$0.x.isFinite || !$0.y.isFinite
          || !$0.rotationDegrees.isFinite || !$0.scale.isFinite
          || !(0...1).contains($0.opacity)
      }) {
        issues.append("\(sceneID.rawValue) contains an invalid prop frame")
      }
    }
    if signature.isEmpty {
      issues.append("\(sceneID.rawValue) has an empty signature")
    }
    return issues
  }
}

enum NexiStoryMotionErrorV4: Error, Equatable, Sendable {
  case invalidBeatMarkers(
    sceneID: NexiV4SceneID,
    actual: [NexiV4BeatMarker]
  )
}

/// Pure authored choreography for all V4 stories. This type owns no view,
/// layer, timer, callback, random generator, touch or gesture state.
enum NexiStoryMotionV4 {
  static let normalizedBeatTimes: [Double] = [0, 0.16, 0.34, 0.66, 0.84]

  static func descriptor(
    for definition: NexiV4SceneDefinition
  ) throws -> NexiStoryMotionDescriptorV4 {
    let actualMarkers = definition.beats.map(\.marker)
    guard actualMarkers == NexiV4BeatMarker.standardOrder else {
      throw NexiStoryMotionErrorV4.invalidBeatMarkers(
        sceneID: definition.id,
        actual: actualMarkers
      )
    }
    return authoredDescriptor(for: definition.id)
  }

  fileprivate static func nodeResponse(
    for node: NexiNodeID
  ) -> NexiStoryNodeResponseV4 {
    switch node {
    case .root:
      NexiStoryNodeResponseV4(0.88, 8.0, 6.5, 0.38, 0.018)
    case .body:
      NexiStoryNodeResponseV4(0.82, 5.5, 5.0, 0.42, 0.025)
    case .pelvis:
      NexiStoryNodeResponseV4(0.76, 4.8, 4.6, 0.52, 0.022)
    case .torso:
      NexiStoryNodeResponseV4(0.80, 4.8, 4.3, 0.48, 0.026)
    case .head:
      NexiStoryNodeResponseV4(1.0, 5.8, 5.2, 0.84, 0.024)
    case .leftEar, .rightEar:
      NexiStoryNodeResponseV4(1.05, 3.0, 3.4, 1.22, 0.018)
    case .hairTuft:
      NexiStoryNodeResponseV4(0.92, 2.6, 2.8, 1.34, 0.016)
    case .tail, .tailTip:
      NexiStoryNodeResponseV4(1.08, 5.2, 4.2, 1.28, 0.020)
    case .leftArm, .rightArm, .leftForearm, .rightForearm, .waveArm:
      NexiStoryNodeResponseV4(1.0, 6.0, 5.4, 1.18, 0.022)
    case .leftPaw, .rightPaw, .waveForearm, .wavePaw:
      NexiStoryNodeResponseV4(1.04, 5.6, 5.2, 1.34, 0.020)
    case .leftLeg, .rightLeg:
      NexiStoryNodeResponseV4(0.78, 3.4, 4.0, 0.74, 0.018)
    case .leftFoot, .rightFoot:
      NexiStoryNodeResponseV4(0.84, 3.8, 3.0, 1.08, 0.014)
    case .eyes, .leftEye, .rightEye, .leftPupil, .rightPupil:
      NexiStoryNodeResponseV4(0.96, 4.2, 2.0, 0.28, 0.010)
    case .neutralBrows, .leftBrow, .rightBrow, .curiousBrows,
      .curiousLeftBrow, .curiousRightBrow:
      NexiStoryNodeResponseV4(0.88, 2.5, 2.0, 0.72, 0.008)
    case .neutralMouth, .happyMouth, .openMouth, .laughMouth,
      .grinMouth, .surpriseMouth, .poutMouth, .yawnMouth:
      NexiStoryNodeResponseV4(0.64, 1.6, 1.8, 0.24, 0.012)
    case .prop:
      NexiStoryNodeResponseV4(1.0, 9.0, 8.0, 1.0, 0.030)
    case .accentA, .accentB:
      NexiStoryNodeResponseV4(0.72, 4.0, 5.0, 0.8, 0.028)
    case .closedEyes:
      NexiStoryNodeResponseV4(0.90, 3.8, 1.8, 0.26, 0.010)
    case .pelvisArt, .tailBaseArt, .tailTipArt, .leftLegArt, .rightLegArt,
      .leftUpperArmArt, .rightUpperArmArt, .leftForearmArt,
      .rightForearmArt, .leftPawArt, .rightPawArt, .leftEarArt,
      .rightEarArt, .leftEarInner, .rightEarInner, .headBase, .muzzle,
      .nose, .leftLid, .rightLid, .leftLowerLid, .rightLowerLid,
      .leftClosedEye, .rightClosedEye:
      .silent
    }
  }

  private static func authoredDescriptor(
    for id: NexiV4SceneID
  ) -> NexiStoryMotionDescriptorV4 {
    switch id {
    case .earRadar:
      make(
        id, .alternatingEarRadar, .listen, .subtle, .none,
        0.82, 1, 0.44, 8,
        [.eyes, .leftEar, .rightEar, .curiousBrows, .tail])
    case .doubleSniff:
      make(
        id, .doubleScentCheck, .investigate, .doublePulse, .sniffSparkle,
        0.91, -1, 0.58, 7,
        [.eyes, .head, .head, .happyMouth, .body])
    case .pawGroom:
      make(
        id, .cheekPawPolish, .groom, .precise, .none,
        0.76, -1, 0.52, 11,
        [.leftArm, .head, .leftArm, .eyes, .body])
    case .stretchAndShake:
      make(
        id, .fullBodyStretchShake, .stretch, .elastic, .none,
        1.08, 1, 0.92, 13,
        [.body, .pelvis, .root, .head, .tail])
    case .tailAmbush:
      make(
        id, .tailTipPounce, .chase, .stalkAndSnap, .none,
        1.12, -1, 0.76, 18,
        [.eyes, .pelvis, .tail, .head, .torso])
    case .foldFirstPlane:
      make(
        id, .foldAndSend, .craft, .arc, .foldFirstPlane,
        0.98, 1, 0.88, 17,
        [.eyes, .leftArm, .rightArm, .head, .wavePaw])
    case .emptyInboxPeek:
      make(
        id, .trayPeekAndSneeze, .investigate, .recoil, .inboxTrayPeek,
        0.94, -1, 0.72, 12,
        [.eyes, .leftFoot, .head, .rightEar, .rightArm])
    case .messageRehearsal:
      make(
        id, .greetingRehearsal, .rehearse, .triplet, .none,
        0.86, 1, 0.60, 15,
        [.eyes, .waveArm, .wavePaw, .leftEar, .head])
    case .boomerangPlane:
      make(
        id, .boomerangTailCatch, .catchAndRecover, .spiral, .boomerangPlane,
        1.18, -1, 1.04, 24,
        [.rightArm, .torso, .head, .tail, .root])
    case .dustyBox:
      make(
        id, .dustyLidSneeze, .reveal, .recoil, .dustyArchiveBox,
        0.92, 1, 0.66, 10,
        [.eyes, .rightArm, .head, .leftEar, .body])
    case .fileItNeatly:
      make(
        id, .cardFileTailPress, .organize, .precise, .fileArchiveCard,
        0.84, -1, 0.50, 9,
        [.eyes, .leftArm, .rightArm, .tail, .head])
    case .tailPillowNap:
      make(
        id, .tailPillowDoze, .rest, .sleepy, .dreamGlyphDrift,
        0.69, 1, 0.54, 6,
        [.head, .tail, .closedEyes, .rightEar, .body])
    case .forgottenStar:
      make(
        id, .archiveStarReveal, .reveal, .ceremonial, .forgottenStarLift,
        0.96, -1, 0.94, 12,
        [.eyes, .rightArm, .leftArm, .happyMouth, .head])
    case .lensSweep:
      make(
        id, .magnifierScan, .search, .sweep, .lensSweep,
        0.88, 1, 0.48, 14,
        [.eyes, .rightArm, .head, .leftEye, .torso])
    case .disappearingClues:
      make(
        id, .vanishingTrailSneak, .search, .stalkAndSnap, .clueFootprints,
        0.93, -1, 0.70, 13,
        [.eyes, .pelvis, .leftFoot, .rightFoot, .head])
    case .questionToIdea:
      make(
        id, .questionMorphIdea, .transform, .reveal, .questionIdeaMorph,
        1.02, 1, 0.90, 19,
        [.curiousBrows, .head, .leftArm, .eyes, .rightArm])
    case .telescopeSurprise:
      make(
        id, .telescopeExtendRecoil, .search, .recoil, .telescopeExtend,
        1.17, -1, 1.02, 21,
        [.eyes, .rightArm, .torso, .root, .head])
    case .cleanSlate:
      make(
        id, .cleanCardReflection, .clean, .precise, .cleanCardWipe,
        0.81, 1, 0.46, 8,
        [.eyes, .leftArm, .rightArm, .surpriseMouth, .hairTuft])
    case .memoryBubbles:
      make(
        id, .thoughtBubbleRecall, .remember, .doublePulse, .memoryBubblePop,
        0.87, -1, 0.82, 11,
        [.head, .closedEyes, .accentA, .leftArm, .body])
    case .oversizedMap:
      make(
        id, .oversizedMapPeek, .navigate, .reveal, .oversizedMapUnfold,
        1.06, 1, 0.96, 16,
        [.rightArm, .leftArm, .root, .leftEar, .head])
    case .rewindRibbon:
      make(
        id, .ribbonSpinRecover, .navigate, .spiral, .rewindRibbonSpiral,
        1.14, -1, 0.86, 27,
        [.eyes, .rightArm, .root, .head, .tail])
    case .listenBothEars:
      make(
        id, .phoneEarSwap, .listen, .triplet, .phoneEarHandoff,
        0.89, 1, 0.56, 12,
        [.eyes, .rightArm, .rightEar, .leftEar, .leftArm])
    case .phantomBuzz:
      make(
        id, .phantomBuzzSearch, .investigate, .doublePulse, .phantomBuzz,
        0.95, -1, 0.62, 14,
        [.rightEar, .rightArm, .torso, .tail, .head])
    case .helloRehearsal:
      make(
        id, .silentHelloVariants, .rehearse, .triplet, .helloPhone,
        0.90, 1, 0.64, 10,
        [.head, .rightArm, .happyMouth, .curiousBrows, .head])
    case .phoneJuggle:
      make(
        id, .phoneThreePointJuggle, .juggle, .recoil, .phoneJuggle,
        1.20, -1, 1.10, 23,
        [.eyes, .leftArm, .rightArm, .tail, .pelvis])
    case .allCaughtCheck:
      make(
        id, .screenCheckThumbsUp, .verify, .precise, .caughtCheck,
        0.83, 1, 0.48, 7,
        [.eyes, .rightArm, .happyMouth, .wavePaw, .tail])
    case .catchTheRing:
      make(
        id, .ringWaveCatchCompress, .catchAndRecover, .arc, .ringCatch,
        1.00, -1, 0.78, 18,
        [.eyes, .leftArm, .rightArm, .surpriseMouth, .head])
    case .tinyHeroPose:
      make(
        id, .miniatureHeroStance, .heroic, .ceremonial, .heroPhone,
        1.04, 1, 0.72, 9,
        [.eyes, .leftFoot, .rightFoot, .torso, .head])
    case .zeroMissedDance:
      make(
        id, .threeBeatPhoneDance, .dance, .rhythm, .missedDance,
        1.16, -1, 1.06, 22,
        [.eyes, .leftFoot, .rightFoot, .rightArm, .root])
    case .typingBubble:
      make(
        id, .typingBubbleRhythm, .communicate, .rhythm, .typingBubble,
        0.92, 1, 0.70, 11,
        [.eyes, .leftArm, .rightArm, .happyMouth, .head])
    case .gentleLaunch:
      make(
        id, .gentlePlaneLoft, .craft, .arc, .gentlePlane,
        0.88, -1, 0.98, 15,
        [.eyes, .rightArm, .leftArm, .head, .rightEar])
    case .whisperBubble:
      make(
        id, .whisperInflatePop, .communicate, .recoil, .whisperBubble,
        1.01, 1, 0.84, 13,
        [.eyes, .head, .happyMouth, .rightEar, .root])
    case .planeLoop:
      make(
        id, .planeFullBodyLoop, .catchAndRecover, .spiral, .planeLoop,
        1.19, -1, 1.08, 26,
        [.rightArm, .head, .tail, .leftArm, .torso])
    case .carefulBookmark:
      make(
        id, .bookmarkPagePress, .preserve, .precise, .bookmarkPress,
        0.82, 1, 0.44, 6,
        [.eyes, .rightArm, .leftArm, .rightArm, .head])
    case .saveAStar:
      make(
        id, .starToNoteCatch, .preserve, .arc, .saveStar,
        0.97, -1, 0.92, 14,
        [.eyes, .leftArm, .rightArm, .torso, .head])
    case .noteTidy:
      make(
        id, .noteCascadeSort, .organize, .triplet, .noteSort,
        1.03, 1, 0.88, 17,
        [.eyes, .leftArm, .rightArm, .tail, .head])
    case .littleSecret:
      make(
        id, .secretWriteFoldLock, .protect, .ceremonial, .littleSecret,
        0.94, -1, 0.60, 8,
        [.eyes, .leftEar, .rightArm, .wavePaw, .body])
    case .wavePractice:
      make(
        id, .warmWavePractice, .rehearse, .triplet, .none,
        0.85, 1, 0.58, 16,
        [.eyes, .waveArm, .wavePaw, .happyMouth, .wavePaw])
    case .friendshipTokens:
      make(
        id, .tokensHeartMerge, .connect, .reveal, .friendshipMerge,
        0.93, -1, 0.76, 12,
        [.eyes, .leftArm, .rightArm, .happyMouth, .head])
    case .emptyPhotoFrame:
      make(
        id, .frameSelfCompose, .connect, .recoil, .photoFrame,
        1.05, 1, 0.82, 20,
        [.eyes, .rightArm, .leftEar, .tail, .root])
    case .paperFriendVisit:
      make(
        id, .paperFriendShoulderHop, .connect, .arc, .paperFriend,
        1.07, -1, 0.94, 15,
        [.eyes, .rightArm, .leftEar, .surpriseMouth, .head])
    case .bubbleOrbit:
      make(
        id, .bubbleOrbitalGather, .connect, .spiral, .bubbleOrbit,
        0.99, 1, 0.90, 21,
        [.eyes, .leftArm, .rightArm, .tail, .head])
    case .chatSprouts:
      make(
        id, .chatSproutWater, .nurture, .growth, .chatSprout,
        1.09, -1, 1.00, 13,
        [.eyes, .leftArm, .rightArm, .pelvis, .head])
    case .bubbleConductor:
      make(
        id, .bubbleTailConduct, .conduct, .rhythm, .bubbleConduct,
        1.13, 1, 0.96, 19,
        [.eyes, .tail, .rightArm, .leftArm, .root])
    case .nexusConstellation:
      make(
        id, .constellationTailTrace, .create, .ceremonial,
        .constellationTrace, 1.10, -1, 1.12, 16,
        [.eyes, .tail, .head, .happyMouth, .root])
    }
  }

  private static func make(
    _ id: NexiV4SceneID,
    _ gesture: NexiStoryGestureV4,
    _ archetype: NexiStoryArchetypeV4,
    _ cadence: NexiStoryCadenceV4,
    _ trajectory: NexiStoryPropTrajectoryV4,
    _ energy: Double,
    _ direction: Double,
    _ lift: Double,
    _ spin: Double,
    _ accents: [NexiNodeID]
  ) -> NexiStoryMotionDescriptorV4 {
    precondition(accents.count == NexiV4BeatMarker.standardOrder.count)
    let shape = cadence.shape
    let beats = NexiV4BeatMarker.standardOrder.indices.map { index in
      NexiStoryBeatMotionV4(
        marker: NexiV4BeatMarker.standardOrder[index],
        normalizedTime: normalizedBeatTimes[index],
        intensity: shape.intensity[index] * energy,
        direction: shape.direction[index] * direction,
        vertical: shape.vertical[index] * lift,
        rotationDegrees: shape.rotation[index] * spin * direction,
        accentNode: accents[index]
      )
    }
    let props = propFrames(
      for: trajectory,
      direction: direction
    )
    let signature = signature(
      archetype: archetype,
      trajectory: trajectory,
      beats: beats,
      props: props
    )
    return NexiStoryMotionDescriptorV4(
      sceneID: id,
      gesture: gesture,
      archetype: archetype,
      propTrajectory: trajectory,
      beats: beats,
      propKeyframes: props,
      signature: signature
    )
  }

  private static func propFrames(
    for trajectory: NexiStoryPropTrajectoryV4,
    direction: Double
  ) -> [NexiStoryPropKeyframeV4] {
    guard trajectory != .none else { return [] }
    let parameters = trajectory.parameters
    let samples = parameters.kind.samples
    let directionSign = direction < 0 ? -1.0 : 1.0
    return NexiV4BeatMarker.standardOrder.indices.map { index in
      let sample = samples[index]
      let scaleRange = parameters.peakScale - parameters.startScale
      return NexiStoryPropKeyframeV4(
        marker: NexiV4BeatMarker.standardOrder[index],
        normalizedTime: normalizedBeatTimes[index],
        x: sample.x * parameters.horizontal * directionSign,
        y: sample.y * parameters.vertical,
        rotationDegrees: sample.rotation * parameters.rotation * directionSign,
        scale: parameters.startScale + sample.scale * scaleRange,
        opacity: sample.opacity
      )
    }
  }

  private static func signature(
    archetype: NexiStoryArchetypeV4,
    trajectory: NexiStoryPropTrajectoryV4,
    beats: [NexiStoryBeatMotionV4],
    props: [NexiStoryPropKeyframeV4]
  ) -> String {
    let beatPart = beats.map {
      [
        String(format: "%.4f", $0.intensity),
        String(format: "%.4f", $0.direction),
        String(format: "%.4f", $0.vertical),
        String(format: "%.4f", $0.rotationDegrees),
        $0.accentNode.rawValue,
      ].joined(separator: ":")
    }.joined(separator: "|")
    let propPart = props.map {
      [
        String(format: "%.3f", $0.x),
        String(format: "%.3f", $0.y),
        String(format: "%.3f", $0.rotationDegrees),
      ].joined(separator: ":")
    }.joined(separator: "|")
    return [archetype.rawValue, trajectory.rawValue, beatPart, propPart]
      .joined(separator: "#")
  }
}

private struct NexiStoryNodeResponseV4: Sendable {
  static let silent = Self(0, 0, 0, 0, 0)

  let weight: Double
  let horizontal: Double
  let vertical: Double
  let rotation: Double
  let scale: Double

  init(
    _ weight: Double,
    _ horizontal: Double,
    _ vertical: Double,
    _ rotation: Double,
    _ scale: Double
  ) {
    self.weight = weight
    self.horizontal = horizontal
    self.vertical = vertical
    self.rotation = rotation
    self.scale = scale
  }
}

private enum NexiStoryCadenceV4: Sendable {
  case subtle
  case doublePulse
  case precise
  case elastic
  case stalkAndSnap
  case triplet
  case arc
  case reveal
  case sweep
  case recoil
  case rhythm
  case ceremonial
  case sleepy
  case spiral
  case growth

  var shape: NexiStoryBeatShapeV4 {
    switch self {
    case .subtle:
      .init(
        [0.22, 0.36, 0.70, 0.42, 0.18],
        [0, 0.18, 0.72, -0.26, 0.04],
        [0, -0.10, -0.22, 0.10, 0],
        [0, 0.22, 0.84, -0.30, 0.04])
    case .doublePulse:
      .init(
        [0.24, 0.52, 0.92, 0.68, 0.20],
        [0, 0.34, 0.82, -0.64, 0.06],
        [0, -0.22, -0.48, -0.18, 0.04],
        [0, 0.30, 0.72, -0.56, 0.08])
    case .precise:
      .init(
        [0.20, 0.46, 0.88, 0.38, 0.16],
        [0, -0.16, 0.48, -0.20, 0],
        [0, -0.12, -0.34, 0.12, 0],
        [0, -0.18, 0.46, -0.16, 0])
    case .elastic:
      .init(
        [0.18, 0.56, 1.00, 0.78, 0.24],
        [0, -0.20, 0.38, -0.46, 0.08],
        [0, 0.28, -0.92, 0.36, 0.04],
        [0, -0.28, 0.66, -0.72, 0.10])
    case .stalkAndSnap:
      .init(
        [0.16, 0.42, 1.00, 0.84, 0.20],
        [0, 0.16, 0.86, -0.72, 0.10],
        [0, 0.10, -0.58, -0.16, 0],
        [0, 0.14, 0.94, -0.78, 0.08])
    case .triplet:
      .init(
        [0.20, 0.44, 0.96, 0.68, 0.18],
        [0, -0.28, 0.74, -0.48, 0.06],
        [0, -0.08, -0.38, -0.12, 0],
        [0, -0.32, 0.78, -0.42, 0.04])
    case .arc:
      .init(
        [0.16, 0.50, 1.00, 0.72, 0.18],
        [0, -0.30, 0.92, 0.46, 0.04],
        [0, 0.18, -0.86, -0.42, 0.02],
        [0, -0.24, 0.88, 0.38, 0.04])
    case .reveal:
      .init(
        [0.18, 0.50, 0.95, 0.74, 0.20],
        [0, -0.18, 0.42, 0.22, 0.02],
        [0, 0.12, -0.72, -0.26, 0],
        [0, -0.16, 0.52, 0.20, 0.02])
    case .sweep:
      .init(
        [0.16, 0.46, 1.00, 0.54, 0.18],
        [0, -0.54, 0.94, -0.34, 0.04],
        [0, -0.08, -0.22, 0.14, 0],
        [0, -0.38, 0.64, -0.24, 0.02])
    case .recoil:
      .init(
        [0.18, 0.54, 1.00, 0.90, 0.24],
        [0, -0.22, 0.88, -0.78, 0.12],
        [0, 0.16, -0.76, 0.62, 0.04],
        [0, -0.20, 0.94, -0.86, 0.12])
    case .rhythm:
      .init(
        [0.24, 0.52, 1.00, 0.78, 0.25],
        [0, -0.42, 0.76, -0.58, 0.08],
        [0, -0.18, -0.66, -0.34, 0.06],
        [0, -0.46, 0.82, -0.64, 0.08])
    case .ceremonial:
      .init(
        [0.18, 0.48, 0.92, 0.66, 0.22],
        [0, -0.14, 0.38, 0.18, 0],
        [0, -0.16, -0.82, -0.30, 0],
        [0, -0.12, 0.42, 0.16, 0])
    case .sleepy:
      .init(
        [0.12, 0.34, 0.68, 0.42, 0.12],
        [0, -0.12, 0.18, -0.10, 0],
        [0, 0.12, 0.42, 0.18, 0.04],
        [0, -0.10, 0.16, -0.08, 0])
    case .spiral:
      .init(
        [0.18, 0.54, 1.00, 0.82, 0.22],
        [0, -0.46, 0.94, -0.72, 0.10],
        [0, 0.14, -0.52, -0.28, 0.02],
        [0, -0.56, 1.00, -0.84, 0.12])
    case .growth:
      .init(
        [0.16, 0.46, 1.00, 0.70, 0.25],
        [0, -0.16, 0.34, -0.20, 0],
        [0, 0.14, -1.00, -0.44, 0],
        [0, -0.14, 0.36, -0.24, 0])
    }
  }
}

private struct NexiStoryBeatShapeV4: Sendable {
  let intensity: [Double]
  let direction: [Double]
  let vertical: [Double]
  let rotation: [Double]

  init(
    _ intensity: [Double],
    _ direction: [Double],
    _ vertical: [Double],
    _ rotation: [Double]
  ) {
    self.intensity = intensity
    self.direction = direction
    self.vertical = vertical
    self.rotation = rotation
  }
}

private enum NexiStoryPropPathKindV4: Sendable {
  case pulse
  case reveal
  case launch
  case orbit
  case sweep
  case trail
  case morph
  case recoil
  case wipe
  case pop
  case unfold
  case spiral
  case handoff
  case vibrate
  case juggle
  case confirm
  case catchCompress
  case anchor
  case dance
  case inflate
  case cascade
  case foldLock
  case merge
  case frame
  case hop
  case grow
  case conduct
  case trace

  var samples: [NexiStoryPropPathSampleV4] {
    switch self {
    case .pulse:
      samples(
        [0, -0.18, -0.50, -0.22, 0],
        [0, 0.12, -0.72, -0.28, 0],
        [0, -0.10, 0.18, -0.12, 0])
    case .reveal:
      samples(
        [-0.44, -0.24, 0, 0.12, 0.06],
        [0.42, 0.18, -0.44, -0.18, 0],
        [-0.36, -0.16, 0.12, 0.04, 0])
    case .launch:
      samples(
        [-0.46, -0.28, 0.18, 1, 0.60],
        [0.38, 0.14, -0.22, -1, -0.58],
        [-0.50, -0.28, 0.08, 1, 0.56])
    case .orbit:
      samples(
        [-0.42, -0.20, 0.78, -0.72, 0.18],
        [0.30, -0.28, -0.82, -0.44, 0.02],
        [-0.38, -0.16, 1, -0.72, 0.14])
    case .sweep:
      samples(
        [-0.72, -0.40, 0.82, -0.66, 0],
        [0.22, -0.08, -0.24, 0.10, 0],
        [-0.34, -0.18, 0.52, -0.28, 0])
    case .trail:
      samples(
        [-0.62, -0.34, 0.78, 0.24, 0],
        [0.40, 0.12, -0.48, -0.18, 0],
        [-0.20, -0.10, 0.32, 0.10, 0])
    case .morph:
      samples(
        [-0.24, -0.12, 0, 0.28, 0.08],
        [0.28, 0.06, -0.78, -0.44, 0],
        [-0.58, -0.32, 0.72, 0.24, 0])
    case .recoil:
      samples(
        [-0.36, -0.18, 0.74, -0.82, 0.08],
        [0.30, 0.06, -0.64, 0.48, 0],
        [-0.30, -0.14, 0.86, -0.74, 0.06])
    case .wipe:
      samples(
        [-0.50, -0.28, 0.68, -0.48, 0],
        [0.20, -0.20, 0.18, -0.18, 0],
        [-0.22, -0.12, 0.34, -0.22, 0])
    case .pop:
      samples(
        [0, -0.18, 0.12, 0.44, 0],
        [0.28, -0.12, -0.80, -0.42, 0],
        [0, -0.20, 0.30, 0.12, 0])
    case .unfold:
      samples(
        [-0.36, -0.18, 0, 0.10, 0],
        [0.28, 0.10, -0.24, -0.08, 0],
        [-0.70, -0.38, 0, 0.20, 0])
    case .spiral:
      samples(
        [-0.48, -0.30, 0.88, -0.74, 0.12],
        [0.30, -0.20, -0.54, -0.36, 0],
        [-0.72, -0.34, 1, -0.82, 0.10])
    case .handoff:
      samples(
        [-0.46, -0.30, 0.62, -0.52, 0],
        [0.32, -0.18, -0.58, -0.34, 0],
        [-0.36, -0.18, 0.54, -0.42, 0])
    case .vibrate:
      samples(
        [-0.18, 0.16, -0.20, 0.18, 0],
        [0.12, -0.08, 0.10, -0.06, 0],
        [-0.72, 0.78, -1, 0.64, 0])
    case .juggle:
      samples(
        [-0.40, -0.62, 0.58, -0.72, 0.08],
        [0.34, -0.46, -0.88, 0.62, 0],
        [-0.44, -0.72, 0.82, -1, 0.06])
    case .confirm:
      samples(
        [-0.34, -0.20, 0, 0.24, 0],
        [0.26, 0.04, -0.24, -0.14, 0],
        [-0.18, -0.08, 0, 0.16, 0])
    case .catchCompress:
      samples(
        [0.72, 0.42, 0, -0.12, 0],
        [-0.34, -0.18, -0.12, 0.06, 0],
        [0.70, 0.42, 0.10, -0.08, 0])
    case .anchor:
      samples(
        [-0.30, -0.16, 0, 0.08, 0],
        [0.28, 0.06, -0.16, -0.08, 0],
        [-0.16, -0.08, 0, 0.06, 0])
    case .dance:
      samples(
        [-0.36, 0.32, -0.44, 0.38, 0],
        [0.26, -0.38, -0.58, -0.26, 0],
        [-0.62, 0.56, -0.84, 0.66, 0])
    case .inflate:
      samples(
        [-0.18, -0.10, 0, 0.22, 0],
        [0.30, 0.02, -0.54, -0.20, 0],
        [-0.20, -0.10, 0.08, 0.18, 0])
    case .cascade:
      samples(
        [-0.56, -0.34, 0.44, -0.28, 0],
        [-0.62, -0.28, 0.58, 0.22, 0],
        [-0.48, -0.24, 0.52, -0.30, 0])
    case .foldLock:
      samples(
        [-0.38, -0.22, 0, 0.16, 0],
        [0.30, 0.08, -0.32, -0.14, 0],
        [-0.42, -0.20, 0.36, 0.12, 0])
    case .merge:
      samples(
        [-0.72, -0.44, 0, 0.18, 0],
        [0.18, -0.06, -0.36, -0.18, 0],
        [-0.36, -0.18, 0.10, 0.08, 0])
    case .frame:
      samples(
        [-0.48, -0.28, 0.18, -0.14, 0],
        [0.34, 0.10, -0.20, -0.08, 0],
        [-0.62, -0.30, 0.42, -0.18, 0])
    case .hop:
      samples(
        [-0.62, -0.36, 0.24, 0.56, 0],
        [0.36, 0.04, -0.78, -0.40, 0],
        [-0.34, -0.16, 0.38, 0.22, 0])
    case .grow:
      samples(
        [0, -0.14, 0.08, 0.18, 0],
        [0.52, 0.20, -1, -0.52, 0],
        [0, -0.12, 0.18, 0.12, 0])
    case .conduct:
      samples(
        [-0.44, -0.62, 0.72, -0.54, 0],
        [0.24, -0.26, -0.62, -0.32, 0],
        [-0.54, -0.78, 0.88, -0.62, 0])
    case .trace:
      samples(
        [-0.60, -0.36, 0.70, 0.40, 0],
        [0.42, 0.04, -0.92, -0.58, 0],
        [-0.42, -0.22, 0.64, 0.30, 0])
    }
  }

  private func samples(
    _ x: [Double],
    _ y: [Double],
    _ rotation: [Double]
  ) -> [NexiStoryPropPathSampleV4] {
    let scale = [0, 0.34, 1, 0.76, 0.18]
    let opacity = [0, 0.58, 1, 0.86, 0]
    return x.indices.map { index in
      NexiStoryPropPathSampleV4(
        x: x[index],
        y: y[index],
        rotation: rotation[index],
        scale: scale[index],
        opacity: opacity[index]
      )
    }
  }
}

private struct NexiStoryPropPathSampleV4: Sendable {
  let x: Double
  let y: Double
  let rotation: Double
  let scale: Double
  let opacity: Double
}

private struct NexiStoryPropPathParametersV4: Sendable {
  let kind: NexiStoryPropPathKindV4
  let horizontal: Double
  let vertical: Double
  let rotation: Double
  let startScale: Double
  let peakScale: Double
}

extension NexiStoryPropTrajectoryV4 {
  fileprivate var parameters: NexiStoryPropPathParametersV4 {
    switch self {
    case .none:
      .init(
        kind: .pulse, horizontal: 0, vertical: 0, rotation: 0,
        startScale: 1, peakScale: 1)
    case .sniffSparkle:
      .init(
        kind: .pulse, horizontal: 18, vertical: 24, rotation: 12,
        startScale: 0.44, peakScale: 1.08)
    case .foldFirstPlane:
      .init(
        kind: .launch, horizontal: 58, vertical: 40, rotation: 28,
        startScale: 0.58, peakScale: 1.02)
    case .inboxTrayPeek:
      .init(
        kind: .reveal, horizontal: 34, vertical: 22, rotation: 16,
        startScale: 0.66, peakScale: 1.04)
    case .boomerangPlane:
      .init(
        kind: .orbit, horizontal: 62, vertical: 46, rotation: 220,
        startScale: 0.54, peakScale: 1.06)
    case .dustyArchiveBox:
      .init(
        kind: .reveal, horizontal: 30, vertical: 26, rotation: 22,
        startScale: 0.70, peakScale: 1.03)
    case .fileArchiveCard:
      .init(
        kind: .confirm, horizontal: 28, vertical: 20, rotation: 14,
        startScale: 0.62, peakScale: 0.98)
    case .dreamGlyphDrift:
      .init(
        kind: .pulse, horizontal: 24, vertical: 38, rotation: 18,
        startScale: 0.40, peakScale: 0.92)
    case .forgottenStarLift:
      .init(
        kind: .reveal, horizontal: 26, vertical: 42, rotation: 24,
        startScale: 0.42, peakScale: 1.14)
    case .lensSweep:
      .init(
        kind: .sweep, horizontal: 44, vertical: 24, rotation: 32,
        startScale: 0.64, peakScale: 1.08)
    case .clueFootprints:
      .init(
        kind: .trail, horizontal: 52, vertical: 30, rotation: 18,
        startScale: 0.48, peakScale: 0.96)
    case .questionIdeaMorph:
      .init(
        kind: .morph, horizontal: 32, vertical: 44, rotation: 72,
        startScale: 0.50, peakScale: 1.16)
    case .telescopeExtend:
      .init(
        kind: .recoil, horizontal: 54, vertical: 34, rotation: 38,
        startScale: 0.62, peakScale: 1.20)
    case .cleanCardWipe:
      .init(
        kind: .wipe, horizontal: 42, vertical: 22, rotation: 24,
        startScale: 0.68, peakScale: 1.02)
    case .memoryBubblePop:
      .init(
        kind: .pop, horizontal: 34, vertical: 46, rotation: 18,
        startScale: 0.38, peakScale: 1.18)
    case .oversizedMapUnfold:
      .init(
        kind: .unfold, horizontal: 40, vertical: 30, rotation: 86,
        startScale: 0.40, peakScale: 1.26)
    case .rewindRibbonSpiral:
      .init(
        kind: .spiral, horizontal: 58, vertical: 40, rotation: 260,
        startScale: 0.46, peakScale: 1.12)
    case .phoneEarHandoff:
      .init(
        kind: .handoff, horizontal: 42, vertical: 34, rotation: 28,
        startScale: 0.60, peakScale: 1.02)
    case .phantomBuzz:
      .init(
        kind: .vibrate, horizontal: 30, vertical: 24, rotation: 20,
        startScale: 0.62, peakScale: 1.06)
    case .helloPhone:
      .init(
        kind: .anchor, horizontal: 26, vertical: 32, rotation: 16,
        startScale: 0.64, peakScale: 1.00)
    case .phoneJuggle:
      .init(
        kind: .juggle, horizontal: 56, vertical: 48, rotation: 190,
        startScale: 0.54, peakScale: 1.10)
    case .caughtCheck:
      .init(
        kind: .confirm, horizontal: 30, vertical: 26, rotation: 12,
        startScale: 0.58, peakScale: 1.04)
    case .ringCatch:
      .init(
        kind: .catchCompress, horizontal: 48, vertical: 34, rotation: 48,
        startScale: 0.46, peakScale: 1.14)
    case .heroPhone:
      .init(
        kind: .anchor, horizontal: 28, vertical: 24, rotation: 10,
        startScale: 0.66, peakScale: 1.02)
    case .missedDance:
      .init(
        kind: .dance, horizontal: 46, vertical: 42, rotation: 110,
        startScale: 0.56, peakScale: 1.08)
    case .typingBubble:
      .init(
        kind: .inflate, horizontal: 34, vertical: 36, rotation: 16,
        startScale: 0.42, peakScale: 1.20)
    case .gentlePlane:
      .init(
        kind: .launch, horizontal: 52, vertical: 46, rotation: 22,
        startScale: 0.56, peakScale: 1.00)
    case .whisperBubble:
      .init(
        kind: .inflate, horizontal: 30, vertical: 40, rotation: 22,
        startScale: 0.36, peakScale: 1.26)
    case .planeLoop:
      .init(
        kind: .orbit, horizontal: 64, vertical: 50, rotation: 250,
        startScale: 0.52, peakScale: 1.08)
    case .bookmarkPress:
      .init(
        kind: .confirm, horizontal: 24, vertical: 18, rotation: 10,
        startScale: 0.64, peakScale: 0.98)
    case .saveStar:
      .init(
        kind: .catchCompress, horizontal: 38, vertical: 44, rotation: 36,
        startScale: 0.40, peakScale: 1.16)
    case .noteSort:
      .init(
        kind: .cascade, horizontal: 46, vertical: 44, rotation: 62,
        startScale: 0.54, peakScale: 1.08)
    case .littleSecret:
      .init(
        kind: .foldLock, horizontal: 32, vertical: 26, rotation: 42,
        startScale: 0.58, peakScale: 1.04)
    case .friendshipMerge:
      .init(
        kind: .merge, horizontal: 44, vertical: 32, rotation: 30,
        startScale: 0.46, peakScale: 1.12)
    case .photoFrame:
      .init(
        kind: .frame, horizontal: 46, vertical: 34, rotation: 74,
        startScale: 0.56, peakScale: 1.18)
    case .paperFriend:
      .init(
        kind: .hop, horizontal: 48, vertical: 44, rotation: 38,
        startScale: 0.42, peakScale: 1.08)
    case .bubbleOrbit:
      .init(
        kind: .orbit, horizontal: 54, vertical: 42, rotation: 210,
        startScale: 0.40, peakScale: 1.14)
    case .chatSprout:
      .init(
        kind: .grow, horizontal: 34, vertical: 52, rotation: 24,
        startScale: 0.34, peakScale: 1.24)
    case .bubbleConduct:
      .init(
        kind: .conduct, horizontal: 50, vertical: 40, rotation: 96,
        startScale: 0.42, peakScale: 1.14)
    case .constellationTrace:
      .init(
        kind: .trace, horizontal: 58, vertical: 54, rotation: 78,
        startScale: 0.32, peakScale: 1.22)
    }
  }
}
