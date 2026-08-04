import Foundation

/// The transform nodes allowed to participate in one organic performance.
/// Omitting a node leaves its ambient channel and bind pose untouched.
struct NexiOrganicParticipationMaskV5: Equatable, Sendable {
  let nodes: Set<NexiNodeID>

  func contains(_ node: NexiNodeID) -> Bool {
    nodes.contains(node)
  }
}

/// Pure structural postprocessor for autonomous Nexi actions.
///
/// This compiler replaces `NexiBehaviorMotionAdapter` for a call site: it
/// applies speed/amplitude once, performs semantic mirroring, and adds organic
/// timing. It owns no layer, timer, view, callback, random source or input API.
enum NexiOrganicMotionV5 {
  static func compile(
    _ clip: NexiClipDefinition,
    event: NexiBehaviorEvent,
    story: NexiV4SceneDefinition? = nil
  ) -> NexiClipDefinition {
    let profile = profile(event: event, story: story)
    let mask = participationMask(for: profile)
    let amplitude = safe(
      event.variation.amplitude,
      fallback: 1,
      limits: 0.25...2
    )
    let speed = safe(
      event.variation.speed,
      fallback: 1,
      limits: 0.5...1.5
    )
    let mirrored = event.variation.isMirrored

    var seenTransformNodes: Set<NexiNodeID> = []
    let transforms: [NexiTransformTrack] = clip.transformTracks.compactMap {
      source -> NexiTransformTrack? in
      guard seenTransformNodes.insert(source.node).inserted else {
        return nil
      }
      guard mask.contains(source.node) || source.node == .prop else {
        return nil
      }

      let destination = mirroredNode(source.node, when: mirrored)
      let times = shiftedTimes(
        profile.timeline.outputTimes,
        by: phaseOffset(for: source.node) * profile.phaseScale
      )
      let actionReference = sample(source, at: 0.34)
      let keyframes = times.indices.map { index in
        var value = sample(
          source,
          at: profile.timeline.sourceProgress[index]
        )
        value = addSubbeat(
          to: value,
          node: source.node,
          frameIndex: index,
          eventSequence: event.sequence,
          profile: profile
        )
        value = addFollowThrough(
          to: value,
          actionReference: actionReference,
          node: source.node,
          normalizedTime: profile.timeline.outputTimes[index],
          profile: profile
        )
        value = preserveFootPlant(
          value,
          node: source.node,
          policy: profile.footPin
        )
        value = varied(value, amplitude: amplitude, mirrored: mirrored)
        return NexiTransformKeyframe(
          time: times[index],
          value: value,
          timing: profile.timeline.timings[index]
        )
      }
      return NexiTransformTrack(node: destination, keyframes: keyframes)
    }

    var seenOpacityNodes: Set<NexiNodeID> = []
    let opacities: [NexiOpacityTrack] = clip.opacityTracks.compactMap {
      source -> NexiOpacityTrack? in
      guard seenOpacityNodes.insert(source.node).inserted else {
        return nil
      }
      let destination = mirroredNode(source.node, when: mirrored)
      let keyframes = profile.timeline.outputTimes.indices.map { index in
        NexiOpacityKeyframe(
          time: profile.timeline.outputTimes[index],
          value: sampleOpacity(
            source,
            at: profile.timeline.sourceProgress[index]
          ),
          timing: profile.timeline.timings[index]
        )
      }
      return NexiOpacityTrack(node: destination, keyframes: keyframes)
    }

    let sourceDuration =
      clip.duration.isFinite && clip.duration > 0
      ? clip.duration
      : 1
    return NexiClipDefinition(
      id: clip.id,
      duration: sourceDuration / speed,
      loop: clip.loop,
      transformTracks: transforms,
      opacityTracks: opacities
    )
  }

  static func participationMask(
    event: NexiBehaviorEvent,
    story: NexiV4SceneDefinition? = nil
  ) -> NexiOrganicParticipationMaskV5 {
    participationMask(for: profile(event: event, story: story))
  }

  private static func profile(
    event: NexiBehaviorEvent,
    story: NexiV4SceneDefinition?
  ) -> NexiOrganicProfileV5 {
    guard let story,
      story.behaviorID == event.behaviorID,
      let descriptor = try? NexiStoryMotionV4.descriptor(for: story)
    else {
      return fallbackProfile(for: event.eventClass)
    }
    return authoredProfile(for: descriptor.gesture)
  }

  private static func fallbackProfile(
    for eventClass: NexiBehaviorEventClass
  ) -> NexiOrganicProfileV5 {
    switch eventClass {
    case .micro:
      profile(.subtle, .all, .both, .attention, 0.60, 0.78)
    case .behavior:
      profile(.standard, .all, .both, .fullBody, 0.82, 1)
    case .hero:
      profile(.elastic, .all, .left, .fullBody, 1, 1.08)
    case .rare:
      profile(.recoil, .all, .none, .fullBody, 1.16, 1.14)
    }
  }

  private static func authoredProfile(
    for gesture: NexiStoryGestureV4
  ) -> NexiOrganicProfileV5 {
    switch gesture {
    case .alternatingEarRadar:
      profile(.subtle, .attention, .both, .attention, 0.88, 0.82)
    case .doubleScentCheck:
      profile(.doublePulse, .attention, .both, .head, 0.94, 0.92)
    case .cheekPawPolish:
      profile(.doublePulse, .leftHand, .both, .leftHand, 0.82, 0.92)
    case .fullBodyStretchShake:
      profile(.elastic, .fullBody, .both, .fullBody, 1.16, 1.08)
    case .tailTipPounce:
      profile(.pounce, .fullBody, .right, .tail, 1.24, 1.12)
    case .foldAndSend:
      profile(.craft, .twoHands, .left, .handsAndProp, 1.02, 1)
    case .trayPeekAndSneeze:
      profile(.recoil, .upperBody, .both, .head, 1.06, 1.04)
    case .greetingRehearsal:
      profile(.triplet, .wave, .both, .wave, 0.94, 1)
    case .boomerangTailCatch:
      profile(.orbit, .fullBody, .right, .handsTailProp, 1.28, 1.12)
    case .dustyLidSneeze:
      profile(.recoil, .upperBody, .both, .head, 1.05, 1.02)
    case .cardFileTailPress:
      profile(.craft, .twoHands, .both, .handsTailProp, 0.88, 0.96)
    case .tailPillowDoze:
      profile(.sleepy, .resting, .both, .headAndTail, 0.70, 0.76)
    case .archiveStarReveal:
      profile(.ceremonial, .twoHands, .both, .handsAndProp, 0.96, 0.94)
    case .magnifierScan:
      profile(.sweep, .rightHand, .both, .attentionAndProp, 0.94, 0.96)
    case .vanishingTrailSneak:
      profile(.pounce, .fullBody, .right, .feetAndHead, 1.10, 1.06)
    case .questionMorphIdea:
      profile(.doublePulse, .twoHands, .both, .handsAndProp, 1.02, 1)
    case .telescopeExtendRecoil:
      profile(.recoil, .fullBody, .left, .attentionAndProp, 1.20, 1.10)
    case .cleanCardReflection:
      profile(.sweep, .twoHands, .both, .handsAndProp, 0.84, 0.90)
    case .thoughtBubbleRecall:
      profile(.doublePulse, .upperBody, .both, .headAndProp, 0.88, 0.92)
    case .oversizedMapPeek:
      profile(.reveal, .twoHands, .both, .handsAndProp, 1.04, 1)
    case .ribbonSpinRecover:
      profile(.orbit, .fullBody, .none, .fullBody, 1.24, 1.12)
    case .phoneEarSwap:
      profile(.doublePulse, .twoHands, .both, .handsAttentionProp, 0.94, 0.98)
    case .phantomBuzzSearch:
      profile(.doublePulse, .upperBody, .both, .handsTailProp, 0.96, 1)
    case .silentHelloVariants:
      profile(.triplet, .rightHand, .both, .headAndRightHand, 0.92, 0.96)
    case .phoneThreePointJuggle:
      profile(.juggle, .fullBody, .left, .handsTailProp, 1.28, 1.14)
    case .screenCheckThumbsUp:
      profile(.doublePulse, .rightHand, .both, .rightHandAndProp, 0.86, 0.90)
    case .ringWaveCatchCompress:
      profile(.recoil, .twoHands, .both, .handsAndProp, 1.06, 1.04)
    case .miniatureHeroStance:
      profile(.ceremonial, .fullBody, .both, .feetAndTorso, 1.04, 1)
    case .threeBeatPhoneDance:
      profile(.triplet, .fullBody, .none, .feetHandsProp, 1.24, 1.12)
    case .typingBubbleRhythm:
      profile(.triplet, .twoHands, .both, .handsAndProp, 0.96, 1)
    case .gentlePlaneLoft:
      profile(.craft, .twoHands, .left, .handsAttentionProp, 0.94, 0.96)
    case .whisperInflatePop:
      profile(.recoil, .upperBody, .both, .headAndProp, 1.06, 1.04)
    case .planeFullBodyLoop:
      profile(.orbit, .fullBody, .right, .handsTailProp, 1.28, 1.14)
    case .bookmarkPagePress:
      profile(.craft, .twoHands, .both, .handsAndProp, 0.80, 0.88)
    case .starToNoteCatch:
      profile(.reveal, .twoHands, .both, .handsAndProp, 0.96, 0.96)
    case .noteCascadeSort:
      profile(.triplet, .twoHands, .left, .handsTailProp, 1.04, 1.02)
    case .secretWriteFoldLock:
      profile(.craft, .rightHand, .both, .rightHandAndProp, 0.82, 0.90)
    case .warmWavePractice:
      profile(.triplet, .wave, .both, .wave, 0.90, 0.96)
    case .tokensHeartMerge:
      profile(.reveal, .twoHands, .both, .handsAndProp, 0.90, 0.94)
    case .frameSelfCompose:
      profile(.recoil, .twoHands, .both, .handsAttentionProp, 1.02, 1.02)
    case .paperFriendShoulderHop:
      profile(.recoil, .upperBody, .both, .attentionAndProp, 1.08, 1.04)
    case .bubbleOrbitalGather:
      profile(.orbit, .twoHands, .both, .handsTailProp, 1.08, 1.04)
    case .chatSproutWater:
      profile(.growth, .fullBody, .both, .handsAndProp, 1.06, 1.02)
    case .bubbleTailConduct:
      profile(.triplet, .fullBody, .left, .handsTailProp, 1.16, 1.08)
    case .constellationTailTrace:
      profile(.ceremonial, .fullBody, .both, .attentionTailProp, 1.10, 1.02)
    }
  }

  private static func profile(
    _ timeline: NexiOrganicTimelineKindV5,
    _ participation: NexiOrganicParticipationKindV5,
    _ footPin: NexiOrganicFootPinV5,
    _ focus: NexiOrganicFocusV5,
    _ pulseStrength: Double,
    _ followThroughScale: Double
  ) -> NexiOrganicProfileV5 {
    NexiOrganicProfileV5(
      timeline: timeline.timeline,
      participation: participation,
      footPin: footPin,
      focus: focus,
      pulseStrength: pulseStrength,
      followThroughScale: followThroughScale,
      phaseScale: timeline == .subtle ? 0.78 : 1
    )
  }

  private static func participationMask(
    for profile: NexiOrganicProfileV5
  ) -> NexiOrganicParticipationMaskV5 {
    NexiOrganicParticipationMaskV5(
      nodes: profile.participation.nodes
    )
  }

  private static func phaseOffset(for node: NexiNodeID) -> Double {
    switch node {
    case .leftEye, .rightEye, .leftPupil, .rightPupil:
      -0.036
    case .eyes, .neutralBrows, .curiousBrows, .leftBrow, .rightBrow,
      .curiousLeftBrow, .curiousRightBrow:
      -0.026
    case .neutralMouth, .happyMouth, .openMouth, .laughMouth, .grinMouth,
      .surpriseMouth, .poutMouth, .yawnMouth, .closedEyes,
      .leftClosedEye, .rightClosedEye, .leftLid, .rightLid,
      .leftLowerLid, .rightLowerLid:
      -0.014
    case .root, .body, .pelvis, .torso, .prop, .accentA, .accentB:
      0
    case .leftArm, .rightArm, .leftUpperArmArt, .rightUpperArmArt,
      .leftForearm, .rightForearm, .leftForearmArt, .rightForearmArt,
      .leftPaw, .rightPaw, .leftPawArt, .rightPawArt,
      .waveArm, .waveForearm, .wavePaw:
      0.008
    case .leftLeg, .rightLeg, .leftLegArt, .rightLegArt,
      .leftFoot, .rightFoot:
      0.012
    case .head, .headBase:
      0.018
    case .leftEar, .leftEarArt, .leftEarInner:
      0.044
    case .rightEar, .rightEarArt, .rightEarInner:
      0.054
    case .hairTuft:
      0.062
    case .tail, .tailTip, .tailBaseArt, .tailTipArt:
      0.082
    default:
      0.018
    }
  }

  private static func shiftedTimes(
    _ source: [Double],
    by offset: Double
  ) -> [Double] {
    guard source.count >= 2 else { return [0, 1] }
    let minimumGap = min(0.008, 0.40 / Double(source.count - 1))
    var result = Array(repeating: 0.0, count: source.count)
    result[0] = 0
    result[result.count - 1] = 1
    guard source.count > 2 else { return result }

    for index in 1..<(source.count - 1) {
      let minimum = result[index - 1] + minimumGap
      let remaining = Double(source.count - 1 - index)
      let maximum = 1 - remaining * minimumGap
      result[index] = min(max(source[index] + offset, minimum), maximum)
    }
    return result
  }

  private static func addSubbeat(
    to source: NexiTransformValue,
    node: NexiNodeID,
    frameIndex: Int,
    eventSequence: UInt64,
    profile: NexiOrganicProfileV5
  ) -> NexiTransformValue {
    guard
      let pulseIndex = profile.timeline.pulseIndices.firstIndex(
        of: frameIndex
      )
    else { return source }
    let focus = profile.focus.weight(for: node)
    guard focus > 0 else { return source }

    let alternation =
      (pulseIndex + Int(eventSequence & 1)).isMultiple(of: 2)
      ? 1.0
      : -1.0
    let strength = profile.pulseStrength * focus
    return NexiTransformValue.offset(
      x: source.x + alternation * strength * 1.25,
      y: source.y - strength * 0.72,
      rotation: source.rotationDegrees + alternation * strength * 3.8,
      scaleX: source.scaleX + strength * 0.008,
      scaleY: source.scaleY + strength * 0.014
    )
  }

  private static func addFollowThrough(
    to source: NexiTransformValue,
    actionReference: NexiTransformValue,
    node: NexiNodeID,
    normalizedTime: Double,
    profile: NexiOrganicProfileV5
  ) -> NexiTransformValue {
    let gain = followThroughGain(for: node) * profile.followThroughScale
    guard gain > 0, normalizedTime > 0.48, normalizedTime < 1 else {
      return source
    }
    let phase = min(1, max(0, (normalizedTime - 0.48) / 0.52))
    let envelope = sin(phase * .pi) * gain
    return NexiTransformValue.offset(
      x: source.x + actionReference.x * envelope,
      y: source.y + actionReference.y * envelope,
      rotation: source.rotationDegrees
        + actionReference.rotationDegrees * envelope,
      scaleX: source.scaleX
        + (actionReference.scaleX - 1) * envelope,
      scaleY: source.scaleY
        + (actionReference.scaleY - 1) * envelope
    )
  }

  private static func followThroughGain(for node: NexiNodeID) -> Double {
    switch node {
    case .tail, .tailTip, .tailBaseArt, .tailTipArt:
      0.38
    case .rightEar, .rightEarArt, .rightEarInner:
      0.29
    case .leftEar, .leftEarArt, .leftEarInner:
      0.23
    case .hairTuft:
      0.27
    case .head, .headBase:
      0.12
    case .leftArm, .leftForearm, .leftPaw,
      .waveArm, .waveForearm, .wavePaw:
      0.13
    case .rightArm, .rightForearm, .rightPaw:
      0.10
    default:
      0
    }
  }

  private static func preserveFootPlant(
    _ source: NexiTransformValue,
    node: NexiNodeID,
    policy: NexiOrganicFootPinV5
  ) -> NexiTransformValue {
    if policy.pins(node) {
      return .identity
    }

    let foundationFactor: Double
    switch policy {
    case .both:
      foundationFactor = 0.34
    case .left, .right:
      foundationFactor = 0.72
    case .none:
      foundationFactor = 1
    }
    switch node {
    case .root, .pelvis:
      return scaled(source, by: foundationFactor)
    case .leftLeg where policy == .left || policy == .both,
      .rightLeg where policy == .right || policy == .both:
      return scaled(source, by: 0.18)
    default:
      return source
    }
  }

  private static func varied(
    _ source: NexiTransformValue,
    amplitude: Double,
    mirrored: Bool
  ) -> NexiTransformValue {
    let direction = mirrored ? -1.0 : 1.0
    return NexiTransformValue.offset(
      x: source.x * amplitude * direction,
      y: source.y * amplitude,
      rotation: source.rotationDegrees * amplitude * direction,
      scaleX: boundedScale(1 + (source.scaleX - 1) * amplitude),
      scaleY: boundedScale(1 + (source.scaleY - 1) * amplitude)
    )
  }

  private static func boundedScale(_ value: Double) -> Double {
    min(max(value.isFinite ? value : 1, 0.62), 1.42)
  }

  private static func scaled(
    _ source: NexiTransformValue,
    by factor: Double
  ) -> NexiTransformValue {
    NexiTransformValue.offset(
      x: source.x * factor,
      y: source.y * factor,
      rotation: source.rotationDegrees * factor,
      scaleX: 1 + (source.scaleX - 1) * factor,
      scaleY: 1 + (source.scaleY - 1) * factor
    )
  }

  private static func sample(
    _ track: NexiTransformTrack,
    at time: Double
  ) -> NexiTransformValue {
    let frames = sanitized(track.keyframes)
    guard let first = frames.first else { return .identity }
    guard frames.count > 1 else { return first.value }
    let time = min(max(time.isFinite ? time : 0, 0), 1)
    if time <= first.time { return first.value }
    if let last = frames.last, time >= last.time { return last.value }

    for pair in zip(frames, frames.dropFirst()) where time <= pair.1.time {
      let span = pair.1.time - pair.0.time
      let progress = span > 0 ? (time - pair.0.time) / span : 0
      return interpolate(pair.0.value, pair.1.value, progress: progress)
    }
    return frames.last?.value ?? .identity
  }

  private static func sanitized(
    _ frames: [NexiTransformKeyframe]
  ) -> [NexiTransformKeyframe] {
    var seen: Set<Double> = []
    return
      frames
      .filter { $0.time.isFinite && (0...1).contains($0.time) }
      .sorted { $0.time < $1.time }
      .filter { seen.insert($0.time).inserted }
  }

  private static func interpolate(
    _ lhs: NexiTransformValue,
    _ rhs: NexiTransformValue,
    progress: Double
  ) -> NexiTransformValue {
    func value(_ lhs: Double, _ rhs: Double) -> Double {
      lhs + (rhs - lhs) * progress
    }
    return NexiTransformValue.offset(
      x: value(lhs.x, rhs.x),
      y: value(lhs.y, rhs.y),
      rotation: value(lhs.rotationDegrees, rhs.rotationDegrees),
      scaleX: value(lhs.scaleX, rhs.scaleX),
      scaleY: value(lhs.scaleY, rhs.scaleY)
    )
  }

  private static func sampleOpacity(
    _ track: NexiOpacityTrack,
    at time: Double
  ) -> Float {
    let frames = sanitizedOpacity(track.keyframes)
    guard let first = frames.first else { return 1 }
    guard frames.count > 1 else { return clampedOpacity(first.value) }
    let time = min(max(time.isFinite ? time : 0, 0), 1)
    if time <= first.time { return clampedOpacity(first.value) }
    if let last = frames.last, time >= last.time {
      return clampedOpacity(last.value)
    }

    for pair in zip(frames, frames.dropFirst()) where time <= pair.1.time {
      let span = pair.1.time - pair.0.time
      let progress = span > 0 ? (time - pair.0.time) / span : 0
      let value =
        Double(pair.0.value)
        + (Double(pair.1.value) - Double(pair.0.value)) * progress
      return clampedOpacity(Float(value))
    }
    return clampedOpacity(frames.last?.value ?? 1)
  }

  private static func sanitizedOpacity(
    _ frames: [NexiOpacityKeyframe]
  ) -> [NexiOpacityKeyframe] {
    var seen: Set<Double> = []
    return
      frames
      .filter { $0.time.isFinite && (0...1).contains($0.time) }
      .sorted { $0.time < $1.time }
      .filter { seen.insert($0.time).inserted }
  }

  private static func clampedOpacity(_ value: Float) -> Float {
    guard value.isFinite else { return 1 }
    return min(max(value, 0), 1)
  }

  private static func mirroredNode(
    _ node: NexiNodeID,
    when mirrored: Bool
  ) -> NexiNodeID {
    guard mirrored else { return node }
    return switch node {
    case .leftLeg: .rightLeg
    case .rightLeg: .leftLeg
    case .leftLegArt: .rightLegArt
    case .rightLegArt: .leftLegArt
    case .leftFoot: .rightFoot
    case .rightFoot: .leftFoot
    case .leftArm: .rightArm
    case .rightArm: .leftArm
    case .leftUpperArmArt: .rightUpperArmArt
    case .rightUpperArmArt: .leftUpperArmArt
    case .leftForearm: .rightForearm
    case .rightForearm: .leftForearm
    case .leftForearmArt: .rightForearmArt
    case .rightForearmArt: .leftForearmArt
    case .leftPaw: .rightPaw
    case .rightPaw: .leftPaw
    case .leftPawArt: .rightPawArt
    case .rightPawArt: .leftPawArt
    case .leftEar: .rightEar
    case .rightEar: .leftEar
    case .leftEarArt: .rightEarArt
    case .rightEarArt: .leftEarArt
    case .leftEarInner: .rightEarInner
    case .rightEarInner: .leftEarInner
    case .leftEye: .rightEye
    case .rightEye: .leftEye
    case .leftPupil: .rightPupil
    case .rightPupil: .leftPupil
    case .leftLid: .rightLid
    case .rightLid: .leftLid
    case .leftLowerLid: .rightLowerLid
    case .rightLowerLid: .leftLowerLid
    case .leftClosedEye: .rightClosedEye
    case .rightClosedEye: .leftClosedEye
    case .leftBrow: .rightBrow
    case .rightBrow: .leftBrow
    case .curiousLeftBrow: .curiousRightBrow
    case .curiousRightBrow: .curiousLeftBrow
    default: node
    }
  }

  private static func safe(
    _ value: Double,
    fallback: Double,
    limits: ClosedRange<Double>
  ) -> Double {
    guard value.isFinite else { return fallback }
    return min(max(value, limits.lowerBound), limits.upperBound)
  }
}

private struct NexiOrganicProfileV5: Sendable {
  let timeline: NexiOrganicTimelineV5
  let participation: NexiOrganicParticipationKindV5
  let footPin: NexiOrganicFootPinV5
  let focus: NexiOrganicFocusV5
  let pulseStrength: Double
  let followThroughScale: Double
  let phaseScale: Double
}

private enum NexiOrganicFootPinV5: Sendable {
  case none
  case left
  case right
  case both

  func pins(_ node: NexiNodeID) -> Bool {
    switch (self, node) {
    case (.left, .leftFoot), (.right, .rightFoot),
      (.both, .leftFoot), (.both, .rightFoot):
      true
    default:
      false
    }
  }
}

private enum NexiOrganicParticipationKindV5: Sendable {
  case all
  case attention
  case resting
  case upperBody
  case leftHand
  case rightHand
  case twoHands
  case wave
  case fullBody

  var nodes: Set<NexiNodeID> {
    switch self {
    case .all:
      Set(NexiNodeID.allCases)
    case .attention:
      Self.attentionNodes
    case .resting:
      Self.attentionNodes.union([.closedEyes, .happyMouth])
    case .upperBody:
      Self.attentionNodes.union(Self.foundationNodes)
        .union(Self.leftArmNodes).union(Self.rightArmNodes)
        .union([.leftFoot, .rightFoot])
    case .leftHand:
      Self.attentionNodes.union(Self.foundationNodes)
        .union(Self.leftArmNodes).union([.leftFoot, .rightFoot])
    case .rightHand:
      Self.attentionNodes.union(Self.foundationNodes)
        .union(Self.rightArmNodes).union([.leftFoot, .rightFoot])
    case .twoHands:
      Self.attentionNodes.union(Self.foundationNodes)
        .union(Self.leftArmNodes).union(Self.rightArmNodes)
        .union([.leftFoot, .rightFoot])
    case .wave:
      Self.attentionNodes.union(Self.foundationNodes)
        .union([
          .rightArm, .waveArm, .waveForearm, .wavePaw,
          .leftFoot, .rightFoot,
        ])
    case .fullBody:
      Self.attentionNodes.union(Self.foundationNodes)
        .union(Self.leftArmNodes).union(Self.rightArmNodes)
        .union([
          .waveArm, .waveForearm, .wavePaw,
          .leftLeg, .rightLeg, .leftLegArt, .rightLegArt,
          .leftFoot, .rightFoot,
        ])
    }
  }

  private static let foundationNodes: Set<NexiNodeID> = [
    .root, .body, .pelvis, .torso,
  ]

  private static let attentionNodes: Set<NexiNodeID> = [
    .body, .torso, .head, .headBase, .hairTuft,
    .eyes, .leftEye, .rightEye, .leftPupil, .rightPupil,
    .leftLid, .rightLid, .leftLowerLid, .rightLowerLid,
    .leftClosedEye, .rightClosedEye, .closedEyes,
    .neutralMouth, .happyMouth, .openMouth, .laughMouth, .grinMouth,
    .surpriseMouth, .poutMouth, .yawnMouth,
    .neutralBrows, .leftBrow, .rightBrow,
    .curiousBrows, .curiousLeftBrow, .curiousRightBrow,
    .leftEar, .rightEar, .leftEarArt, .rightEarArt,
    .leftEarInner, .rightEarInner,
    .tail, .tailTip, .tailBaseArt, .tailTipArt,
  ]

  private static let leftArmNodes: Set<NexiNodeID> = [
    .leftArm, .leftUpperArmArt, .leftForearm, .leftForearmArt,
    .leftPaw, .leftPawArt,
  ]

  private static let rightArmNodes: Set<NexiNodeID> = [
    .rightArm, .rightUpperArmArt, .rightForearm, .rightForearmArt,
    .rightPaw, .rightPawArt,
  ]
}

private enum NexiOrganicFocusV5: Sendable {
  case attention
  case head
  case tail
  case leftHand
  case rightHand
  case wave
  case fullBody
  case handsAndProp
  case handsTailProp
  case attentionAndProp
  case headAndProp
  case headAndTail
  case handsAttentionProp
  case headAndRightHand
  case rightHandAndProp
  case feetAndHead
  case feetAndTorso
  case feetHandsProp
  case attentionTailProp

  func weight(for node: NexiNodeID) -> Double {
    switch self {
    case .attention:
      return Self.weight(
        node,
        primary: [
          .eyes, .leftEye, .rightEye, .head,
          .leftEar, .rightEar,
        ])
    case .head:
      return Self.weight(node, primary: [.head, .eyes, .leftEye, .rightEye])
    case .tail:
      return Self.weight(node, primary: [.tail, .tailTip])
    case .leftHand:
      return Self.weight(node, primary: [.leftArm])
    case .rightHand:
      return Self.weight(node, primary: [.rightArm])
    case .wave:
      return Self.weight(node, primary: [.waveArm, .waveForearm, .wavePaw])
    case .fullBody:
      return 0.72
    case .handsAndProp:
      return Self.weight(node, primary: [.leftArm, .rightArm, .prop])
    case .handsTailProp:
      return Self.weight(node, primary: [.leftArm, .rightArm, .tail, .prop])
    case .attentionAndProp:
      return Self.weight(node, primary: [.eyes, .head, .leftEar, .rightEar, .prop])
    case .headAndProp:
      return Self.weight(node, primary: [.head, .eyes, .prop])
    case .headAndTail:
      return Self.weight(node, primary: [.head, .tail, .closedEyes])
    case .handsAttentionProp:
      return Self.weight(
        node,
        primary: [.leftArm, .rightArm, .eyes, .head, .prop]
      )
    case .headAndRightHand:
      return Self.weight(node, primary: [.head, .rightArm, .happyMouth])
    case .rightHandAndProp:
      return Self.weight(node, primary: [.rightArm, .wavePaw, .prop])
    case .feetAndHead:
      return Self.weight(node, primary: [.leftFoot, .rightFoot, .head, .eyes])
    case .feetAndTorso:
      return Self.weight(node, primary: [.leftFoot, .rightFoot, .torso, .head])
    case .feetHandsProp:
      return Self.weight(
        node,
        primary: [.leftFoot, .rightFoot, .leftArm, .rightArm, .prop]
      )
    case .attentionTailProp:
      return Self.weight(node, primary: [.eyes, .head, .tail, .prop])
    }
  }

  private static func weight(
    _ node: NexiNodeID,
    primary: Set<NexiNodeID>
  ) -> Double {
    if primary.contains(node) { return 1 }
    switch node {
    case .root, .body, .pelvis, .torso:
      return 0.24
    default:
      return 0
    }
  }
}

private enum NexiOrganicTimelineKindV5: Equatable, Sendable {
  case subtle
  case standard
  case doublePulse
  case triplet
  case elastic
  case pounce
  case craft
  case recoil
  case ceremonial
  case sweep
  case reveal
  case orbit
  case sleepy
  case juggle
  case growth

  var timeline: NexiOrganicTimelineV5 {
    switch self {
    case .subtle:
      timeline(
        [0, 0.12, 0.28, 0.52, 0.78, 1],
        [0, 0.16, 0.34, 0.66, 0.84, 1],
        pulses: [2]
      )
    case .standard:
      timeline(
        [0, 0.14, 0.32, 0.63, 0.84, 1],
        [0, 0.16, 0.34, 0.66, 0.84, 1],
        pulses: [2]
      )
    case .doublePulse:
      timeline(
        [0, 0.11, 0.25, 0.38, 0.52, 0.68, 0.84, 1],
        [0, 0.16, 0.34, 0.20, 0.36, 0.66, 0.84, 1],
        pulses: [2, 4]
      )
    case .triplet:
      timeline(
        [0, 0.09, 0.21, 0.32, 0.43, 0.55, 0.67, 0.84, 1],
        [0, 0.16, 0.34, 0.20, 0.34, 0.20, 0.36, 0.84, 1],
        pulses: [2, 4, 6]
      )
    case .elastic:
      timeline(
        [0, 0.13, 0.29, 0.46, 0.58, 0.72, 0.86, 1],
        [0, 0.16, 0.34, 0.52, 0.66, 0.76, 0.84, 1],
        pulses: [2, 4]
      )
    case .pounce:
      timeline(
        [0, 0.10, 0.28, 0.43, 0.55, 0.70, 0.86, 1],
        [0, 0.16, 0.28, 0.34, 0.54, 0.70, 0.84, 1],
        pulses: [3]
      )
    case .craft:
      timeline(
        [0, 0.12, 0.26, 0.39, 0.53, 0.68, 0.84, 1],
        [0, 0.16, 0.26, 0.34, 0.48, 0.66, 0.84, 1],
        pulses: [3, 4]
      )
    case .recoil:
      timeline(
        [0, 0.11, 0.28, 0.46, 0.58, 0.72, 0.87, 1],
        [0, 0.16, 0.34, 0.58, 0.70, 0.60, 0.84, 1],
        pulses: [2, 4]
      )
    case .ceremonial:
      timeline(
        [0, 0.15, 0.33, 0.54, 0.70, 0.86, 1],
        [0, 0.16, 0.34, 0.58, 0.72, 0.84, 1],
        pulses: [2]
      )
    case .sweep:
      timeline(
        [0, 0.10, 0.24, 0.40, 0.57, 0.73, 0.87, 1],
        [0, 0.16, 0.26, 0.40, 0.56, 0.70, 0.84, 1],
        pulses: [2, 4]
      )
    case .reveal:
      timeline(
        [0, 0.14, 0.31, 0.50, 0.66, 0.84, 1],
        [0, 0.16, 0.34, 0.54, 0.70, 0.84, 1],
        pulses: [2, 3]
      )
    case .orbit:
      timeline(
        [0, 0.09, 0.22, 0.36, 0.50, 0.64, 0.77, 0.89, 1],
        [0, 0.16, 0.28, 0.40, 0.54, 0.66, 0.76, 0.86, 1],
        pulses: [2, 4, 6]
      )
    case .sleepy:
      timeline(
        [0, 0.18, 0.39, 0.62, 0.84, 1],
        [0, 0.16, 0.34, 0.66, 0.84, 1],
        pulses: []
      )
    case .juggle:
      timeline(
        [0, 0.08, 0.19, 0.30, 0.41, 0.53, 0.65, 0.76, 0.88, 1],
        [0, 0.16, 0.34, 0.20, 0.38, 0.22, 0.40, 0.66, 0.84, 1],
        pulses: [2, 4, 6]
      )
    case .growth:
      timeline(
        [0, 0.13, 0.29, 0.47, 0.65, 0.83, 1],
        [0, 0.16, 0.30, 0.46, 0.66, 0.84, 1],
        pulses: [2, 3, 4]
      )
    }
  }

  private func timeline(
    _ output: [Double],
    _ source: [Double],
    pulses: [Int]
  ) -> NexiOrganicTimelineV5 {
    let timings = output.indices.map { index -> NexiTiming in
      if pulses.contains(index) { return .spring }
      if index == 0 || index == 1 { return .easeOut }
      if index == output.count - 1 { return .easeInOut }
      return .easeInOut
    }
    return NexiOrganicTimelineV5(
      outputTimes: output,
      sourceProgress: source,
      timings: timings,
      pulseIndices: pulses
    )
  }
}

private struct NexiOrganicTimelineV5: Sendable {
  let outputTimes: [Double]
  let sourceProgress: [Double]
  let timings: [NexiTiming]
  let pulseIndices: [Int]
}
