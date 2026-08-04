import Foundation

/// Broad semantic choreography families. Each family has a visibly different
/// center of gravity, prop path and silhouette while stable per-ID parameters
/// keep the 45 authored performances distinct within a family.
enum NexiPerformanceFamilyV4: String, CaseIterable, Sendable {
  case universal
  case plane
  case phone
  case search
  case archive
  case note
  case bubbles
}

/// Procedurally compiles V4 storyboard metadata into clips understood by the
/// current native renderer. There is intentionally no touch or gesture input:
/// the same semantic definition always produces the same authored motion.
enum NexiPerformanceLibraryV4 {
  /// Five narrative beat boundaries plus the final bind-pose completion.
  static let normalizedKeyframeTimes: [Double] = [
    0, 0.16, 0.34, 0.66, 0.84, 1,
  ]

  static func clip(
    for definition: NexiV4SceneDefinition,
    in scene: NexiSceneDefinition
  ) -> NexiClipDefinition {
    let parameters = parameters(for: definition.id)
    let family = semanticFamily(for: definition, in: scene)
    let profile = profile(for: family, parameters: parameters)
    let storyMotion = try? NexiStoryMotionV4.descriptor(for: definition)

    var animatedNodes: [NexiNodeID] = [
      .root,
      .body,
      .pelvis,
      .torso,
      .head,
      .hairTuft,
      .eyes,
      .leftPupil,
      .rightPupil,
      .leftEar,
      .rightEar,
      .tail,
      .tailTip,
      .leftLeg,
      .rightLeg,
      .leftFoot,
      .rightFoot,
      .leftArm,
      .rightArm,
      .leftForearm,
      .rightForearm,
      .leftPaw,
      .rightPaw,
      .neutralBrows,
      .curiousBrows,
    ]
    if usesWaveReplacement(storyMotion) {
      animatedNodes += [.waveArm, .waveForearm, .wavePaw]
    }
    var transforms = animatedNodes.map { node in
      motionTrack(
        node,
        action: profile.pose(for: node),
        parameters: parameters,
        storyMotion: storyMotion
      )
    }

    var opacity = facialTracks(for: definition, scene: scene)
    opacity += waveVisibilityTracks(for: storyMotion)
    if hasConcreteProp(definition) {
      transforms.append(
        propTrack(
          profile: profile,
          parameters: parameters,
          storyMotion: storyMotion
        )
      )
      opacity.append(
        propOpacityTrack(
          tier: definition.tier,
          storyMotion: storyMotion
        )
      )
    }

    return NexiClipDefinition(
      id: "v4.\(definition.id.rawValue)",
      duration: definition.duration,
      loop: .once,
      transformTracks: transforms,
      opacityTracks: opacity
    )
  }

  static func semanticFamily(
    for definition: NexiV4SceneDefinition,
    in scene: NexiSceneDefinition
  ) -> NexiPerformanceFamilyV4 {
    let props = definition.props
    if !props.isDisjoint(with: [.phone, .ringWave, .checkmark]) {
      return .phone
    }
    if !props.isDisjoint(with: [
      .magnifier, .footprints, .questionMark, .lightbulb, .telescope,
      .recentCard, .cloth, .thoughtBubble, .map, .timelineRibbon,
    ]) {
      return .search
    }
    if !props.isDisjoint(with: [
      .archiveBox, .archiveCard, .dreamGlyph,
    ]) {
      return .archive
    }
    if !props.isDisjoint(with: [
      .note, .bookmark, .pencil, .envelope, .lock,
    ]) {
      return .note
    }
    if !props.isDisjoint(with: [
      .paperSheet, .paperPlane, .inboxTray,
    ]) {
      return .plane
    }
    if !props.isDisjoint(with: [
      .speechBubble, .pawTokens, .heart, .photoFrame, .paperFriend,
      .chatBubbles, .seed, .wateringCan, .musicNote, .constellation,
    ]) {
      return .bubbles
    }

    if case .emptyState(let context) = definition.context {
      return fallbackFamily(for: context)
    }
    return fallbackFamily(for: scene.id, universal: true)
  }

  private static func fallbackFamily(
    for scene: NexiSceneID,
    universal: Bool = false
  ) -> NexiPerformanceFamilyV4 {
    if universal { return .universal }
    switch scene {
    case .emptyInbox, .emptyConversation:
      return .plane
    case .emptyArchive:
      return .archive
    case .emptySearch, .emptyRecentSearch:
      return .search
    case .emptyCalls, .noMissedCalls:
      return .phone
    case .emptySavedMessages:
      return .note
    case .emptyContacts, .emptyCommunities:
      return .bubbles
    }
  }

  private static func hasConcreteProp(
    _ definition: NexiV4SceneDefinition
  ) -> Bool {
    definition.props.contains { $0 != .none }
  }

  private static func motionTrack(
    _ node: NexiNodeID,
    action: NexiTransformValue,
    parameters: NexiPerformanceParametersV4,
    storyMotion: NexiStoryMotionDescriptorV4?
  ) -> NexiTransformTrack {
    let uniqueness = uniquenessFactor(for: node) * parameters.quirk
    let adjustedAction = NexiTransformValue.offset(
      x: action.x + uniqueness * 0.32,
      y: action.y + abs(uniqueness) * 0.12,
      rotation: action.rotationDegrees + uniqueness,
      scaleX: action.scaleX,
      scaleY: action.scaleY
    )
    let values: [NexiTransformValue]
    if let impulses = storyMotion?.impulses(for: node), impulses.count == 5 {
      values =
        impulses.map {
          storyValue(
            base: adjustedAction,
            impulse: $0,
            parameters: parameters
          )
        } + [.identity]
    } else {
      values = [
        .identity,
        scaled(adjustedAction, by: 0.14),
        scaled(adjustedAction, by: -0.34),
        adjustedAction,
        scaled(adjustedAction, by: -0.18 * parameters.rebound),
        .identity,
      ]
    }
    return NexiTransformTrack(
      node: node,
      keyframes: zip(normalizedKeyframeTimes, values).enumerated().map {
        index, pair in
        NexiTransformKeyframe(
          time: pair.0,
          value: pair.1,
          timing: transformTiming(at: index)
        )
      }
    )
  }

  private static func propTrack(
    profile: NexiPerformanceProfileV4,
    parameters: NexiPerformanceParametersV4,
    storyMotion: NexiStoryMotionDescriptorV4?
  ) -> NexiTransformTrack {
    if let authored = storyMotion?.propKeyframes,
      authored.count == NexiStoryMotionV4.normalizedBeatTimes.count
    {
      let values =
        authored.map { frame in
          NexiTransformValue.offset(
            x: frame.x * parameters.amplitude + parameters.quirk * 0.18,
            y: frame.y * parameters.amplitude,
            rotation: frame.rotationDegrees * parameters.amplitude,
            scaleX: 1 + (frame.scale - 1) * parameters.amplitude,
            scaleY: 1 + (frame.scale - 1) * parameters.amplitude
          )
        } + [.identity]
      return NexiTransformTrack(
        node: .prop,
        keyframes: zip(normalizedKeyframeTimes, values).enumerated().map {
          index, pair in
          NexiTransformKeyframe(
            time: pair.0,
            value: pair.1,
            timing: transformTiming(at: index)
          )
        }
      )
    }

    let direction = parameters.direction
    let start = NexiTransformValue.offset(
      x: -18 * direction,
      y: 14,
      rotation: -12 * direction,
      scaleX: 0.62,
      scaleY: 0.62
    )
    let attention = NexiTransformValue.offset(
      x: -14 * direction,
      y: 10,
      rotation: -8 * direction,
      scaleX: 0.74,
      scaleY: 0.74
    )
    let anticipation = NexiTransformValue.offset(
      x: -7 * direction,
      y: 4,
      rotation: -4 * direction,
      scaleX: 0.90,
      scaleY: 0.90
    )
    let action = adjusted(
      profile.propAction,
      by: parameters.amplitude,
      quirk: parameters.quirk * 0.8
    )
    let reaction = adjusted(
      profile.propReaction,
      by: parameters.amplitude,
      quirk: -parameters.quirk * 0.45
    )
    let values = [
      start, attention, anticipation, action, reaction, .identity,
    ]
    return NexiTransformTrack(
      node: .prop,
      keyframes: zip(normalizedKeyframeTimes, values).enumerated().map {
        index, pair in
        NexiTransformKeyframe(
          time: pair.0,
          value: pair.1,
          timing: transformTiming(at: index)
        )
      }
    )
  }

  private static func propOpacityTrack(
    tier: NexiBehaviorEventClass,
    storyMotion: NexiStoryMotionDescriptorV4?
  ) -> NexiOpacityTrack {
    let peak: Float = tier == .micro ? 0.82 : 1
    let values: [Float]
    if let authored = storyMotion?.propKeyframes,
      authored.count == NexiStoryMotionV4.normalizedBeatTimes.count
    {
      values = authored.map { Float($0.opacity) * peak } + [0]
    } else {
      values = [0, 0.34, peak, peak, 0.74, 0]
    }
    return NexiOpacityTrack(
      node: .prop,
      keyframes: zip(normalizedKeyframeTimes, values).enumerated().map {
        index, pair in
        NexiOpacityKeyframe(
          time: pair.0,
          value: pair.1,
          timing: opacityTiming(at: index)
        )
      }
    )
  }

  private static func usesWaveReplacement(
    _ storyMotion: NexiStoryMotionDescriptorV4?
  ) -> Bool {
    switch storyMotion?.gesture {
    case .greetingRehearsal, .warmWavePractice:
      true
    default:
      false
    }
  }

  private static func waveVisibilityTracks(
    for storyMotion: NexiStoryMotionDescriptorV4?
  ) -> [NexiOpacityTrack] {
    guard usesWaveReplacement(storyMotion) else { return [] }
    return [
      faceTrack(.rightArm, values: [1, 0.18, 0, 0, 0.24, 1]),
      faceTrack(.waveArm, values: [0, 0.82, 1, 1, 0.76, 0]),
    ]
  }

  private static func facialTracks(
    for definition: NexiV4SceneDefinition,
    scene: NexiSceneDefinition
  ) -> [NexiOpacityTrack] {
    let base = baseFace(for: scene.expression)
    let faces = beatFaces(
      from: definition.faceSequence,
      returningTo: base
    )
    let profiles = faces.map(faceOpacity)
    let mouthNodes: [NexiNodeID] = [
      .neutralMouth, .happyMouth, .openMouth, .laughMouth,
      .grinMouth, .surpriseMouth, .poutMouth, .yawnMouth,
    ]
    let mouthTracks = mouthNodes.map { node in
      faceTrack(
        node,
        values: faces.map { mouthNode(for: $0) == node ? 1 : 0 }
      )
    }
    return mouthTracks + [
      faceTrack(.neutralBrows, values: profiles.map(\.neutralBrows)),
      faceTrack(.curiousBrows, values: profiles.map(\.curiousBrows)),
      faceTrack(.eyes, values: profiles.map(\.openEyes)),
      faceTrack(.closedEyes, values: profiles.map(\.closedEyes)),
    ]
  }

  /// Exactly one mouth silhouette is visible at every narrative beat. This
  /// avoids the milky cross-fade produced by stacking semi-transparent mouths
  /// and makes speech-like micro expressions read at small empty-state sizes.
  private static func mouthNode(for face: NexiV4Face) -> NexiNodeID {
    switch face {
    case .neutral, .focused:
      .neutralMouth
    case .curious, .pleased, .hopeful, .warm, .relieved:
      .happyMouth
    case .bashful, .amused:
      .openMouth
    case .joyful:
      .laughMouth
    case .mischievous, .proud, .heroic:
      .grinMouth
    case .surprised, .puzzled, .starry:
      .surpriseMouth
    case .cautious:
      .poutMouth
    case .sleepy:
      .yawnMouth
    }
  }

  private static func beatFaces(
    from source: [NexiV4Face],
    returningTo base: NexiV4Face
  ) -> [NexiV4Face] {
    guard let first = source.first else {
      return Array(repeating: base, count: normalizedKeyframeTimes.count)
    }
    let second = source.indices.contains(1) ? source[1] : first
    let action = source.indices.contains(2) ? source[2] : second
    let reaction = source.last ?? action
    return [first, first, second, action, reaction, base]
  }

  private static func faceTrack(
    _ node: NexiNodeID,
    values: [Float]
  ) -> NexiOpacityTrack {
    NexiOpacityTrack(
      node: node,
      keyframes: zip(normalizedKeyframeTimes, values).enumerated().map {
        index, pair in
        NexiOpacityKeyframe(
          time: pair.0,
          value: pair.1,
          timing: opacityTiming(at: index)
        )
      }
    )
  }

  private static func faceOpacity(
    _ face: NexiV4Face
  ) -> NexiFaceOpacityV4 {
    switch face {
    case .neutral:
      NexiFaceOpacityV4(0.72, 0, 1, 0, 1, 0)
    case .curious:
      NexiFaceOpacityV4(0.76, 0.04, 0.08, 0.92, 1, 0)
    case .pleased:
      NexiFaceOpacityV4(1, 0, 0.82, 0.18, 0.86, 0.14)
    case .focused:
      NexiFaceOpacityV4(0.48, 0.05, 0.12, 0.88, 1, 0)
    case .sleepy:
      NexiFaceOpacityV4(0.32, 0, 0.72, 0.28, 0.12, 0.88)
    case .surprised:
      NexiFaceOpacityV4(0, 1, 0.82, 0.18, 1, 0)
    case .bashful:
      NexiFaceOpacityV4(0.88, 0, 0.72, 0.28, 0.84, 0.16)
    case .mischievous:
      NexiFaceOpacityV4(0.78, 0, 0.08, 0.92, 0.92, 0.08)
    case .proud:
      NexiFaceOpacityV4(0.96, 0, 0.78, 0.22, 0.92, 0.08)
    case .hopeful:
      NexiFaceOpacityV4(0.90, 0.02, 0.16, 0.84, 1, 0)
    case .cautious:
      NexiFaceOpacityV4(0.50, 0.10, 0.10, 0.90, 0.96, 0.04)
    case .warm:
      NexiFaceOpacityV4(1, 0, 0.86, 0.14, 0.80, 0.20)
    case .puzzled:
      NexiFaceOpacityV4(0.28, 0.62, 0.08, 0.92, 1, 0)
    case .amused:
      NexiFaceOpacityV4(0.96, 0, 0.66, 0.34, 0.76, 0.24)
    case .relieved:
      NexiFaceOpacityV4(0.90, 0, 0.78, 0.22, 0.72, 0.28)
    case .starry:
      NexiFaceOpacityV4(0.82, 0.22, 0.38, 0.62, 1, 0)
    case .heroic:
      NexiFaceOpacityV4(0.90, 0, 0.10, 0.90, 1, 0)
    case .joyful:
      NexiFaceOpacityV4(1, 0, 0.70, 0.30, 0.48, 0.52)
    }
  }

  private static func baseFace(
    for expression: NexiExpression
  ) -> NexiV4Face {
    switch expression {
    case .happy:
      .pleased
    case .curious:
      .curious
    case .surprised:
      .surprised
    case .sleepy:
      .sleepy
    }
  }

  private static func transformTiming(at index: Int) -> NexiTiming {
    switch index {
    case 0, 1:
      .easeOut
    case 2:
      .spring
    case 3:
      .easeInOut
    case 4:
      .spring
    default:
      .easeInOut
    }
  }

  private static func opacityTiming(at index: Int) -> NexiTiming {
    switch index {
    case 0, 1:
      .easeOut
    case 2, 3:
      .linear
    default:
      .easeInOut
    }
  }

  private static func scaled(
    _ value: NexiTransformValue,
    by factor: Double
  ) -> NexiTransformValue {
    NexiTransformValue.offset(
      x: value.x * factor,
      y: value.y * factor,
      rotation: value.rotationDegrees * factor,
      scaleX: 1 + (value.scaleX - 1) * factor,
      scaleY: 1 + (value.scaleY - 1) * factor
    )
  }

  private static func storyValue(
    base: NexiTransformValue,
    impulse: NexiStoryNodeImpulseV4,
    parameters: NexiPerformanceParametersV4
  ) -> NexiTransformValue {
    let baseFactor: Double
    switch impulse.marker {
    case .attention:
      baseFactor = 0.08
    case .anticipation:
      baseFactor = -0.24
    case .action:
      baseFactor = 0.62
    case .reaction:
      baseFactor = -0.14 * parameters.rebound
    case .settle:
      baseFactor = 0.04
    }

    let participation = 0.55 + min(1.45, impulse.multiplier) * 0.55
    let foundation = scaled(base, by: baseFactor * participation)
    let amplitude = parameters.amplitude
    let scaleDelta = impulse.scaleDelta * amplitude
    let isLift = impulse.y < 0
    let scaleX =
      foundation.scaleX
      + scaleDelta * (isLift ? -0.45 : 0.65)
    let scaleY =
      foundation.scaleY
      + scaleDelta * (isLift ? 1 : -0.50)

    return NexiTransformValue.offset(
      x: foundation.x + impulse.x * amplitude,
      y: foundation.y + impulse.y * amplitude,
      rotation: foundation.rotationDegrees
        + impulse.rotationDegrees * amplitude,
      scaleX: scaleX,
      scaleY: scaleY
    )
  }

  private static func adjusted(
    _ value: NexiTransformValue,
    by amplitude: Double,
    quirk: Double
  ) -> NexiTransformValue {
    NexiTransformValue.offset(
      x: value.x * amplitude + quirk * 0.30,
      y: value.y * amplitude + abs(quirk) * 0.12,
      rotation: value.rotationDegrees * amplitude + quirk,
      scaleX: 1 + (value.scaleX - 1) * amplitude,
      scaleY: 1 + (value.scaleY - 1) * amplitude
    )
  }

  private static func uniquenessFactor(for node: NexiNodeID) -> Double {
    switch node {
    case .root: 0.34
    case .body: -0.26
    case .pelvis: 0.18
    case .torso: 0.42
    case .head: 0.88
    case .hairTuft: 1.46
    case .eyes: -0.72
    case .leftEar: 1.12
    case .rightEar: -1.04
    case .tail: 1.38
    case .leftLeg: -0.48
    case .rightLeg: 0.54
    case .leftFoot: -0.76
    case .rightFoot: 0.82
    case .leftArm: -1.22
    case .rightArm: 1.26
    default: 0.20
    }
  }

  private static func parameters(
    for id: NexiV4SceneID
  ) -> NexiPerformanceParametersV4 {
    let seed = stableHash(id.rawValue)
    let direction =
      stableUnit(seed, salt: 0xA11C_E001) < 0.5
      ? -1.0 : 1.0
    return NexiPerformanceParametersV4(
      direction: direction,
      amplitude: 0.88 + stableUnit(seed, salt: 0xA11C_E002) * 0.28,
      quirk: -1 + stableUnit(seed, salt: 0xA11C_E003) * 2,
      rebound: 0.78 + stableUnit(seed, salt: 0xA11C_E004) * 0.30
    )
  }

  private static func stableHash(_ value: String) -> UInt64 {
    var hash: UInt64 = 0xCBF2_9CE4_8422_2325
    for byte in value.utf8 {
      hash ^= UInt64(byte)
      hash &*= 0x0000_0100_0000_01B3
    }
    return hash
  }

  private static func stableUnit(_ seed: UInt64, salt: UInt64) -> Double {
    var value = seed ^ salt
    value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
    value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
    value ^= value >> 31
    return Double(value >> 11) * (1.0 / 9_007_199_254_740_992.0)
  }

  private static func profile(
    for family: NexiPerformanceFamilyV4,
    parameters: NexiPerformanceParametersV4
  ) -> NexiPerformanceProfileV4 {
    let d = parameters.direction
    let a = parameters.amplitude
    func pose(
      _ x: Double = 0,
      _ y: Double = 0,
      _ rotation: Double = 0,
      _ scaleX: Double = 1,
      _ scaleY: Double = 1
    ) -> NexiTransformValue {
      adjusted(
        .offset(
          x: x * d,
          y: y,
          rotation: rotation * d,
          scaleX: scaleX,
          scaleY: scaleY
        ),
        by: a,
        quirk: 0
      )
    }

    switch family {
    case .universal:
      return NexiPerformanceProfileV4(
        root: pose(4, -4, 4, 0.98, 1.03),
        body: pose(3, -2, 4),
        torso: pose(2, -1, 5, 0.98, 1.03),
        head: pose(4, -2, 7),
        eyes: pose(2.7, -0.8),
        leftEar: pose(0, 0, -10),
        rightEar: pose(0, 0, 8),
        tail: pose(0, 0, 15),
        leftArm: pose(-1, -3, -18),
        rightArm: pose(1, -4, 22),
        propAction: pose(10, -12, 8, 1.04, 1.04),
        propReaction: pose(-7, -16, -6, 0.90, 0.90)
      )
    case .plane:
      return NexiPerformanceProfileV4(
        root: pose(5, -8, 6, 0.96, 1.07),
        body: pose(4, -4, 6),
        torso: pose(3, -3, 8, 0.97, 1.05),
        head: pose(5, -4, 9),
        eyes: pose(3.4, -2.0),
        leftEar: pose(0, 0, -12),
        rightEar: pose(0, 0, 10),
        tail: pose(0, 0, -20),
        leftArm: pose(-3, -5, -30),
        rightArm: pose(4, -8, 44),
        propAction: pose(50, -22, 26, 1.04, 1.04),
        propReaction: pose(65, -30, 38, 0.78, 0.78)
      )
    case .phone:
      return NexiPerformanceProfileV4(
        root: pose(2, 1, 2, 1.01, 0.99),
        body: pose(2, 1, 3),
        torso: pose(1, 2, 3, 1.01, 0.99),
        head: pose(4, 2, 6),
        eyes: pose(2.8, 1.2),
        leftEar: pose(0, 0, -4),
        rightEar: pose(0, 0, 13),
        tail: pose(0, 0, -9),
        leftArm: pose(-2, -2, -10),
        rightArm: pose(5, -11, -42),
        propAction: pose(13, -19, 7, 1.02, 1.02),
        propReaction: pose(10, -16, -5, 0.96, 0.96)
      )
    case .search:
      return NexiPerformanceProfileV4(
        root: pose(7, 2, 6, 0.99, 1.01),
        body: pose(5, 1, 6),
        torso: pose(4, 1, 7, 0.99, 1.02),
        head: pose(7, 1, 10),
        eyes: pose(3.6, 0.3),
        leftEar: pose(0, 0, -14),
        rightEar: pose(0, 0, 6),
        tail: pose(0, 0, 13),
        leftArm: pose(-4, -3, -22),
        rightArm: pose(5, -5, 28),
        propAction: pose(21, -8, 12, 1.08, 1.08),
        propReaction: pose(-16, -5, -10, 0.96, 0.96)
      )
    case .archive:
      return NexiPerformanceProfileV4(
        root: pose(1, 6, 2, 1.05, 0.94),
        body: pose(2, 4, 3, 1.03, 0.96),
        torso: pose(1, 3, 3, 1.04, 0.95),
        head: pose(2, 5, 6),
        eyes: pose(1.2, 2.2),
        leftEar: pose(0, 0, 9),
        rightEar: pose(0, 0, -8),
        tail: pose(0, 0, 18),
        leftArm: pose(-3, 3, -20),
        rightArm: pose(3, 3, 20),
        propAction: pose(1, 6, 2, 1.10, 1.10),
        propReaction: pose(-1, 3, -2, 0.94, 0.94)
      )
    case .note:
      return NexiPerformanceProfileV4(
        root: pose(2, 2, 2, 1.01, 0.99),
        body: pose(2, 2, 3),
        torso: pose(1, 2, 3, 1.02, 0.98),
        head: pose(3, 5, 5),
        eyes: pose(2.6, 1.8),
        leftEar: pose(0, 0, -5),
        rightEar: pose(0, 0, 7),
        tail: pose(0, 0, 8),
        leftArm: pose(-4, -5, -24),
        rightArm: pose(4, -5, 24),
        propAction: pose(1, -11, -4, 1.04, 1.04),
        propReaction: pose(-3, -9, 5, 0.96, 0.96)
      )
    case .bubbles:
      return NexiPerformanceProfileV4(
        root: pose(4, -7, 5, 0.96, 1.07),
        body: pose(4, -3, 6),
        torso: pose(3, -3, 6, 0.97, 1.05),
        head: pose(5, -4, 8),
        eyes: pose(3.2, -1.0),
        leftEar: pose(0, 0, -11),
        rightEar: pose(0, 0, 12),
        tail: pose(0, 0, 22),
        leftArm: pose(-6, -5, -38),
        rightArm: pose(6, -5, 38),
        propAction: pose(15, -19, 14, 1.16, 1.16),
        propReaction: pose(-12, -22, -12, 0.88, 0.88)
      )
    }
  }
}

private struct NexiPerformanceParametersV4: Sendable {
  let direction: Double
  let amplitude: Double
  let quirk: Double
  let rebound: Double
}

private struct NexiPerformanceProfileV4: Sendable {
  let root: NexiTransformValue
  let body: NexiTransformValue
  let torso: NexiTransformValue
  let head: NexiTransformValue
  let eyes: NexiTransformValue
  let leftEar: NexiTransformValue
  let rightEar: NexiTransformValue
  let tail: NexiTransformValue
  let leftArm: NexiTransformValue
  let rightArm: NexiTransformValue
  let propAction: NexiTransformValue
  let propReaction: NexiTransformValue

  func pose(for node: NexiNodeID) -> NexiTransformValue {
    switch node {
    case .root: root
    case .body: body
    case .pelvis:
      .offset(
        x: body.x * 0.12,
        y: max(0, -root.y) * 0.22,
        rotation: -torso.rotationDegrees * 0.32,
        scaleX: 1 + (body.scaleX - 1) * 0.35,
        scaleY: 1 + (body.scaleY - 1) * 0.35
      )
    case .torso: torso
    case .head: head
    case .hairTuft:
      .offset(
        x: head.x * 0.10,
        y: -abs(head.y) * 0.10,
        rotation: head.rotationDegrees * 1.28,
        scaleX: 1,
        scaleY: 1
      )
    case .eyes: eyes
    case .leftEar: leftEar
    case .rightEar: rightEar
    case .tail: tail
    case .leftLeg:
      legPose(rotationFactor: -0.54, xFactor: -0.08)
    case .rightLeg:
      legPose(rotationFactor: -0.28, xFactor: 0.08)
    case .leftFoot:
      footPose(rotationFactor: -0.72, xFactor: -0.12)
    case .rightFoot:
      footPose(rotationFactor: -0.38, xFactor: 0.12)
    case .leftArm: leftArm
    case .rightArm: rightArm
    default: .identity
    }
  }

  private func legPose(
    rotationFactor: Double,
    xFactor: Double
  ) -> NexiTransformValue {
    .offset(
      x: body.x * xFactor,
      y: max(0, -root.y) * 0.12,
      rotation: root.rotationDegrees * rotationFactor,
      scaleX: 1,
      scaleY: 1 + max(0, -root.y) * 0.0025
    )
  }

  private func footPose(
    rotationFactor: Double,
    xFactor: Double
  ) -> NexiTransformValue {
    .offset(
      x: body.x * xFactor,
      y: max(0, -root.y) * 0.16,
      rotation: root.rotationDegrees * rotationFactor,
      scaleX: 1 + abs(root.rotationDegrees) * 0.002,
      scaleY: 1
    )
  }
}

private struct NexiFaceOpacityV4: Sendable {
  let happyMouth: Float
  let surpriseMouth: Float
  let neutralBrows: Float
  let curiousBrows: Float
  let openEyes: Float
  let closedEyes: Float

  init(
    _ happyMouth: Float,
    _ surpriseMouth: Float,
    _ neutralBrows: Float,
    _ curiousBrows: Float,
    _ openEyes: Float,
    _ closedEyes: Float
  ) {
    self.happyMouth = happyMouth
    self.surpriseMouth = surpriseMouth
    self.neutralBrows = neutralBrows
    self.curiousBrows = curiousBrows
    self.openEyes = openEyes
    self.closedEyes = closedEyes
  }
}
