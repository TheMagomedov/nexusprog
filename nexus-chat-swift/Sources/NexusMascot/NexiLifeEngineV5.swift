import Foundation

// MARK: - Shared numeric helpers

private func nexiV5Clamp(
  _ value: Double,
  to range: ClosedRange<Double>,
  fallback: Double
) -> Double {
  guard value.isFinite else { return fallback }
  return min(max(value, range.lowerBound), range.upperBound)
}

private func nexiV5Unit(_ value: Double, fallback: Double = 0) -> Double {
  nexiV5Clamp(value, to: 0...1, fallback: fallback)
}

private func nexiV5DecayRetention(
  elapsed: TimeInterval,
  halfLife: TimeInterval
) -> Double {
  guard elapsed.isFinite, elapsed > 0 else { return 1 }
  guard halfLife.isFinite, halfLife > 0 else { return 0 }
  return pow(0.5, elapsed / halfLife)
}

private func nexiV5Lerp(_ start: Double, _ end: Double, _ amount: Double) -> Double {
  start + (end - start) * nexiV5Unit(amount)
}

private func nexiV5WrappedUnit(_ value: Double) -> Double {
  guard value.isFinite else { return 0 }
  let remainder = value.truncatingRemainder(dividingBy: 1)
  return remainder >= 0 ? remainder : remainder + 1
}

// MARK: - Laterality

/// The expressive side used by a performance. This is a stable personality
/// trait rather than a random mirror bit: repeated use is balanced without
/// erasing Nexi's dominant side.
enum NexiLifeSideV5: String, CaseIterable, Codable, Hashable, Sendable {
  case left
  case right

  var opposite: Self {
    switch self {
    case .left: .right
    case .right: .left
    }
  }
}

struct NexiLateralityV5: Equatable, Sendable {
  let dominantSide: NexiLifeSideV5
  private(set) var lastExpressiveSide: NexiLifeSideV5?
  private(set) var consecutiveUses: Int
  private(set) var leftUses: UInt64
  private(set) var rightUses: UInt64

  init(
    dominantSide: NexiLifeSideV5,
    lastExpressiveSide: NexiLifeSideV5? = nil,
    consecutiveUses: Int = 0,
    leftUses: UInt64 = 0,
    rightUses: UInt64 = 0
  ) {
    self.dominantSide = dominantSide
    self.lastExpressiveSide = lastExpressiveSide
    self.consecutiveUses = max(0, consecutiveUses)
    self.leftUses = leftUses
    self.rightUses = rightUses
  }

  /// Resolves an authored proposal while preventing a visible same-side
  /// streak and slowly correcting a large lifetime imbalance.
  func preferredSide(proposed: NexiLifeSideV5) -> NexiLifeSideV5 {
    if let lastExpressiveSide, consecutiveUses >= 2 {
      return lastExpressiveSide.opposite
    }
    if leftUses > rightUses &+ 2 {
      return .right
    }
    if rightUses > leftUses &+ 2 {
      return .left
    }
    return proposed
  }

  mutating func record(_ side: NexiLifeSideV5) {
    if lastExpressiveSide == side {
      consecutiveUses = min(consecutiveUses + 1, 1_000)
    } else {
      lastExpressiveSide = side
      consecutiveUses = 1
    }
    switch side {
    case .left:
      leftUses &+= 1
    case .right:
      rightUses &+= 1
    }
  }
}

enum NexiLifeDeterminismV5 {
  static func dominantSide(seed: UInt64) -> NexiLifeSideV5 {
    mixed(seed ^ 0x4E45_5849_4C49_4645) & 1 == 0 ? .left : .right
  }

  static func unit(seed: UInt64) -> Double {
    let value = mixed(seed)
    return Double(value >> 11) * (1.0 / 9_007_199_254_740_992.0)
  }

  /// Stable across processes and OS releases, unlike Swift's `Hasher`.
  static func stableHash(_ value: String) -> UInt64 {
    var hash: UInt64 = 0xcbf2_9ce4_8422_2325
    for byte in value.utf8 {
      hash ^= UInt64(byte)
      hash &*= 0x0000_0100_0000_01B3
    }
    return hash
  }

  private static func mixed(_ input: UInt64) -> UInt64 {
    var value = input &+ 0x9E37_79B9_7F4A_7C15
    value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
    value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
    return value ^ (value >> 31)
  }
}

// MARK: - Affect

/// Continuous affect avoids snapping between named expressions. Mood remains
/// the authored baseline; performances add short-lived impulses which decay
/// exponentially back toward that baseline.
struct NexiAffectV5: Equatable, Sendable {
  /// Negative to positive emotional tone, normalized to -1...1.
  let valence: Double
  /// Physical alertness, normalized to 0...1.
  let arousal: Double
  let curiosity: Double
  let confidence: Double
  let socialWarmth: Double

  init(
    valence: Double,
    arousal: Double,
    curiosity: Double,
    confidence: Double,
    socialWarmth: Double
  ) {
    self.valence = nexiV5Clamp(valence, to: -1...1, fallback: 0)
    self.arousal = nexiV5Unit(arousal, fallback: 0.5)
    self.curiosity = nexiV5Unit(curiosity, fallback: 0.5)
    self.confidence = nexiV5Unit(confidence, fallback: 0.5)
    self.socialWarmth = nexiV5Unit(socialWarmth, fallback: 0.5)
  }

  static func baseline(for mood: NexiBehaviorMood) -> Self {
    switch mood {
    case .serene:
      Self(
        valence: 0.34, arousal: 0.28, curiosity: 0.40,
        confidence: 0.62, socialWarmth: 0.64
      )
    case .curious:
      Self(
        valence: 0.42, arousal: 0.56, curiosity: 0.91,
        confidence: 0.54, socialWarmth: 0.58
      )
    case .playful:
      Self(
        valence: 0.76, arousal: 0.78, curiosity: 0.72,
        confidence: 0.72, socialWarmth: 0.84
      )
    case .focused:
      Self(
        valence: 0.26, arousal: 0.50, curiosity: 0.61,
        confidence: 0.80, socialWarmth: 0.38
      )
    case .sleepy:
      Self(
        valence: 0.25, arousal: 0.12, curiosity: 0.22,
        confidence: 0.44, socialWarmth: 0.54
      )
    }
  }

  func blended(toward target: Self, amount: Double) -> Self {
    Self(
      valence: nexiV5Lerp(valence, target.valence, amount),
      arousal: nexiV5Lerp(arousal, target.arousal, amount),
      curiosity: nexiV5Lerp(curiosity, target.curiosity, amount),
      confidence: nexiV5Lerp(confidence, target.confidence, amount),
      socialWarmth: nexiV5Lerp(
        socialWarmth,
        target.socialWarmth,
        amount
      )
    )
  }

  func decayed(
    toward baseline: Self,
    elapsed: TimeInterval,
    halfLife: TimeInterval
  ) -> Self {
    let retention = nexiV5DecayRetention(
      elapsed: elapsed,
      halfLife: halfLife
    )
    return Self(
      valence: baseline.valence + (valence - baseline.valence) * retention,
      arousal: baseline.arousal + (arousal - baseline.arousal) * retention,
      curiosity: baseline.curiosity
        + (curiosity - baseline.curiosity) * retention,
      confidence: baseline.confidence
        + (confidence - baseline.confidence) * retention,
      socialWarmth: baseline.socialWarmth
        + (socialWarmth - baseline.socialWarmth) * retention
    )
  }

  func stimulated(
    by eventClass: NexiBehaviorEventClass,
    mood: NexiBehaviorMood,
    storyID: NexiV4SceneID?
  ) -> Self {
    let amount: Double
    let arousalLift: Double
    switch eventClass {
    case .micro:
      amount = 0.12
      arousalLift = 0.025
    case .behavior:
      amount = 0.22
      arousalLift = 0.055
    case .hero:
      amount = 0.32
      arousalLift = 0.09
    case .rare:
      amount = 0.40
      arousalLift = 0.12
    }

    let motif = NexiPerceptualSignatureV5.motionMotif(
      for: storyID,
      behaviorID: nil
    )
    var target = Self.baseline(for: mood)
    switch motif {
    case .orientation, .inspection, .tracking, .discovery, .memory,
      .navigation, .transformation:
      target = Self(
        valence: target.valence + 0.05,
        arousal: target.arousal + 0.08,
        curiosity: target.curiosity + 0.16,
        confidence: target.confidence,
        socialWarmth: target.socialWarmth
      )
    case .social, .conversation, .friendship, .community, .nurture:
      target = Self(
        valence: target.valence + 0.12,
        arousal: target.arousal + 0.05,
        curiosity: target.curiosity,
        confidence: target.confidence + 0.04,
        socialWarmth: target.socialWarmth + 0.18
      )
    case .bodyPlay, .paperFlight, .celebration:
      target = Self(
        valence: target.valence + 0.16,
        arousal: target.arousal + 0.14,
        curiosity: target.curiosity + 0.04,
        confidence: target.confidence + 0.10,
        socialWarmth: target.socialWarmth + 0.06
      )
    case .rest:
      target = Self(
        valence: target.valence + 0.05,
        arousal: 0.08,
        curiosity: target.curiosity - 0.10,
        confidence: target.confidence,
        socialWarmth: target.socialWarmth + 0.04
      )
    case .selfCare, .organization, .telephony, .secrecy, .generic:
      break
    }

    let blended = blended(toward: target, amount: amount)
    return Self(
      valence: blended.valence,
      arousal: blended.arousal + arousalLift,
      curiosity: blended.curiosity,
      confidence: blended.confidence,
      socialWarmth: blended.socialWarmth
    )
  }

  /// Normalized perceptual distance used by tests and future expression
  /// blending. Valence has a two-unit range, so it contributes half weight.
  func distance(to other: Self) -> Double {
    (abs(valence - other.valence) * 0.5
      + abs(arousal - other.arousal)
      + abs(curiosity - other.curiosity)
      + abs(confidence - other.confidence)
      + abs(socialWarmth - other.socialWarmth)) / 5
  }
}

// MARK: - Attention

enum NexiAttentionTargetV5: Equatable, Hashable, Sendable {
  case environment(NexiSceneID)
  case viewer
  case behavior(NexiBehaviorID)
  case story(NexiV4SceneID)
  case prop(NexiV4Prop)
}

struct NexiAttentionV5: Equatable, Sendable {
  let target: NexiAttentionTargetV5
  let salience: Double
  let acquiredAt: TimeInterval

  init(
    target: NexiAttentionTargetV5,
    salience: Double,
    acquiredAt: TimeInterval
  ) {
    self.target = target
    self.salience = nexiV5Unit(salience, fallback: 0.2)
    self.acquiredAt = acquiredAt.isFinite ? acquiredAt : 0
  }

  func shifted(
    to target: NexiAttentionTargetV5,
    salience: Double,
    at timestamp: TimeInterval
  ) -> Self {
    Self(target: target, salience: salience, acquiredAt: timestamp)
  }

  func decayed(elapsed: TimeInterval, halfLife: TimeInterval) -> Self {
    let retention = nexiV5DecayRetention(
      elapsed: elapsed,
      halfLife: halfLife
    )
    return Self(
      target: target,
      salience: 0.12 + (salience - 0.12) * retention,
      acquiredAt: acquiredAt
    )
  }

  func dwellDuration(at timestamp: TimeInterval) -> TimeInterval {
    guard timestamp.isFinite else { return 0 }
    return max(0, timestamp - acquiredAt)
  }
}

// MARK: - Physiology

enum NexiBreathStageV5: String, CaseIterable, Codable, Hashable, Sendable {
  case inhale
  case crest
  case exhale
  case rest
}

struct NexiPhysiologyV5: Equatable, Sendable {
  /// Normalized 0..<1 phase. Zero begins the inhale.
  let breathPhase: Double
  let breathPeriod: TimeInterval
  let activation: Double
  let fatigue: Double

  init(
    breathPhase: Double,
    breathPeriod: TimeInterval,
    activation: Double,
    fatigue: Double
  ) {
    self.breathPhase = nexiV5WrappedUnit(breathPhase)
    self.breathPeriod = nexiV5Clamp(
      breathPeriod,
      to: 2.2...6.4,
      fallback: 4
    )
    self.activation = nexiV5Unit(activation, fallback: 0.5)
    self.fatigue = nexiV5Unit(fatigue, fallback: 0.1)
  }

  var breathStage: NexiBreathStageV5 {
    switch breathPhase {
    case ..<0.42: .inhale
    case ..<0.50: .crest
    case ..<0.88: .exhale
    default: .rest
    }
  }

  /// Smooth 0...1 expansion suitable for subtle chest/body scaling.
  var breathExpansion: Double {
    0.5 - 0.5 * cos(2 * Double.pi * breathPhase)
  }

  func advanced(
    by elapsed: TimeInterval,
    restingActivation: Double
  ) -> Self {
    guard elapsed.isFinite, elapsed > 0 else { return self }
    let resting = nexiV5Unit(restingActivation, fallback: 0.4)
    let activationRetention = nexiV5DecayRetention(
      elapsed: elapsed,
      halfLife: 6.5
    )
    let fatigueRetention = nexiV5DecayRetention(
      elapsed: elapsed,
      halfLife: 24
    )
    let nextActivation =
      resting
      + (activation - resting) * activationRetention
    let nextFatigue = fatigue * fatigueRetention
    let targetPeriod = Self.period(
      activation: nextActivation,
      fatigue: nextFatigue
    )
    let periodRetention = nexiV5DecayRetention(
      elapsed: elapsed,
      halfLife: 4
    )
    let nextPeriod =
      targetPeriod
      + (breathPeriod - targetPeriod) * periodRetention
    let integrationPeriod = max(2.2, (breathPeriod + nextPeriod) * 0.5)
    return Self(
      breathPhase: breathPhase + elapsed / integrationPeriod,
      breathPeriod: nextPeriod,
      activation: nextActivation,
      fatigue: nextFatigue
    )
  }

  func stimulated(by eventClass: NexiBehaviorEventClass) -> Self {
    let activationLift: Double
    let fatigueLift: Double
    switch eventClass {
    case .micro:
      activationLift = 0.025
      fatigueLift = 0.004
    case .behavior:
      activationLift = 0.07
      fatigueLift = 0.015
    case .hero:
      activationLift = 0.13
      fatigueLift = 0.035
    case .rare:
      activationLift = 0.18
      fatigueLift = 0.06
    }
    let nextActivation = nexiV5Unit(activation + activationLift)
    let nextFatigue = nexiV5Unit(fatigue + fatigueLift)
    return Self(
      breathPhase: breathPhase,
      breathPeriod: Self.period(
        activation: nextActivation,
        fatigue: nextFatigue
      ),
      activation: nextActivation,
      fatigue: nextFatigue
    )
  }

  static func period(activation: Double, fatigue: Double) -> TimeInterval {
    let safeActivation = nexiV5Unit(activation, fallback: 0.4)
    let safeFatigue = nexiV5Unit(fatigue, fallback: 0.1)
    return nexiV5Clamp(
      5.15 - safeActivation * 2.05 + safeFatigue * 0.72,
      to: 2.2...6.4,
      fallback: 4
    )
  }
}

// MARK: - Perceptual signature and anti-repeat memory

enum NexiPerceptualMotionV5: String, CaseIterable, Codable, Hashable, Sendable {
  case orientation
  case selfCare
  case bodyPlay
  case paperFlight
  case inspection
  case social
  case organization
  case rest
  case discovery
  case tracking
  case transformation
  case memory
  case navigation
  case telephony
  case celebration
  case conversation
  case secrecy
  case friendship
  case community
  case nurture
  case generic
}

enum NexiPerceptualSilhouetteV5: String, CaseIterable, Codable, Hashable,
  Sendable
{
  case compact
  case upright
  case asymmetric
  case wide
  case crouched
  case reaching
  case propCentered
}

enum NexiPerceptualTempoV5: String, CaseIterable, Codable, Hashable, Sendable {
  case micro
  case measured
  case steady
  case quick
  case expansive
  case elastic
  case ceremonial
}

enum NexiPerceptualEnergyV5: String, CaseIterable, Codable, Hashable, Sendable {
  case low
  case medium
  case high
}

enum NexiPerceptualPropFamilyV5: String, CaseIterable, Codable, Hashable,
  Sendable
{
  case none
  case paper
  case container
  case optical
  case memory
  case phone
  case message
  case note
  case friendship
  case community
  case effect
  case other
}

/// Deliberately excludes semantic behavior identity. Two different authored
/// stories that read as the same pose/tempo/prop still collide perceptually.
struct NexiPerceptualSignatureV5: Equatable, Hashable, Sendable {
  let motion: NexiPerceptualMotionV5
  let silhouette: NexiPerceptualSilhouetteV5
  let tempo: NexiPerceptualTempoV5
  let energy: NexiPerceptualEnergyV5
  let propFamily: NexiPerceptualPropFamilyV5
  let mood: NexiBehaviorMood
  let expressiveSide: NexiLifeSideV5

  static func make(
    for event: NexiBehaviorEvent,
    storyID: NexiV4SceneID? = nil,
    expressiveSide: NexiLifeSideV5
  ) -> Self {
    let resolvedStory =
      storyID
      ?? NexiV4SceneID(rawValue: event.behaviorID.rawValue)
    let motion = motionMotif(
      for: resolvedStory,
      behaviorID: event.behaviorID
    )
    let effectiveEnergy = nexiV5Unit(
      event.context.energy * event.variation.amplitude,
      fallback: event.context.energy
    )
    let energy: NexiPerceptualEnergyV5
    switch effectiveEnergy {
    case ..<0.34: energy = .low
    case ..<0.72: energy = .medium
    default: energy = .high
    }

    return Self(
      motion: motion,
      silhouette: silhouette(for: motion),
      tempo: tempo(for: event),
      energy: energy,
      propFamily: propFamily(
        for: resolvedStory,
        behaviorID: event.behaviorID
      ),
      mood: event.context.mood,
      expressiveSide: expressiveSide
    )
  }

  func similarity(to other: Self) -> Double {
    var result = 0.0
    if motion == other.motion { result += 0.34 }
    if silhouette == other.silhouette { result += 0.18 }
    if propFamily == other.propFamily { result += 0.16 }
    if tempo == other.tempo { result += 0.12 }
    if energy == other.energy { result += 0.08 }
    if mood == other.mood { result += 0.06 }
    if expressiveSide == other.expressiveSide { result += 0.06 }
    return nexiV5Unit(result)
  }

  static func motionMotif(
    for storyID: NexiV4SceneID?,
    behaviorID: NexiBehaviorID?
  ) -> NexiPerceptualMotionV5 {
    if let storyID {
      switch storyID {
      case .earRadar, .doubleSniff, .listenBothEars:
        return .orientation
      case .pawGroom:
        return .selfCare
      case .stretchAndShake, .tailAmbush, .phoneJuggle:
        return .bodyPlay
      case .foldFirstPlane, .boomerangPlane, .gentleLaunch, .planeLoop:
        return .paperFlight
      case .emptyInboxPeek, .dustyBox, .lensSweep:
        return .inspection
      case .messageRehearsal, .helloRehearsal, .wavePractice,
        .paperFriendVisit:
        return .social
      case .fileItNeatly, .cleanSlate, .allCaughtCheck,
        .carefulBookmark, .noteTidy:
        return .organization
      case .tailPillowNap:
        return .rest
      case .forgottenStar, .telescopeSurprise, .saveAStar:
        return .discovery
      case .disappearingClues:
        return .tracking
      case .questionToIdea:
        return .transformation
      case .memoryBubbles, .rewindRibbon:
        return .memory
      case .oversizedMap:
        return .navigation
      case .phantomBuzz, .catchTheRing:
        return .telephony
      case .tinyHeroPose, .zeroMissedDance:
        return .celebration
      case .typingBubble, .whisperBubble:
        return .conversation
      case .littleSecret:
        return .secrecy
      case .friendshipTokens, .emptyPhotoFrame:
        return .friendship
      case .bubbleOrbit, .bubbleConductor, .nexusConstellation:
        return .community
      case .chatSprouts:
        return .nurture
      }
    }

    let raw = behaviorID?.rawValue.lowercased() ?? ""
    if raw.contains("eye") || raw.contains("ear")
      || raw.contains("sniff") || raw.contains("listen")
    {
      return .orientation
    }
    if raw.contains("wave") || raw.contains("friend") {
      return .social
    }
    if raw.contains("phone") || raw.contains("ring") {
      return .telephony
    }
    if raw.contains("plane") || raw.contains("send") {
      return .paperFlight
    }
    if raw.contains("tail") || raw.contains("bounce")
      || raw.contains("stretch")
    {
      return .bodyPlay
    }
    if raw.contains("sleep") || raw.contains("dream") {
      return .rest
    }
    if raw.contains("search") || raw.contains("detect") {
      return .tracking
    }
    return .generic
  }

  private static func silhouette(
    for motion: NexiPerceptualMotionV5
  ) -> NexiPerceptualSilhouetteV5 {
    switch motion {
    case .orientation, .rest:
      .compact
    case .social:
      .upright
    case .selfCare, .secrecy, .telephony:
      .asymmetric
    case .bodyPlay, .celebration, .community:
      .wide
    case .inspection, .tracking:
      .crouched
    case .paperFlight:
      .reaching
    case .organization, .discovery, .transformation, .memory,
      .navigation, .conversation, .friendship, .nurture, .generic:
      .propCentered
    }
  }

  private static func tempo(
    for event: NexiBehaviorEvent
  ) -> NexiPerceptualTempoV5 {
    switch event.eventClass {
    case .micro:
      return .micro
    case .rare:
      return event.variation.speed > 1.05 ? .elastic : .ceremonial
    case .hero:
      return event.variation.speed > 1.08 ? .elastic : .expansive
    case .behavior:
      if event.variation.speed < 0.93 { return .measured }
      if event.variation.speed > 1.08 { return .quick }
      return .steady
    }
  }

  private static func propFamily(
    for storyID: NexiV4SceneID?,
    behaviorID: NexiBehaviorID
  ) -> NexiPerceptualPropFamilyV5 {
    if let storyID {
      let raw = storyID.rawValue
      if raw.hasPrefix("emptyCalls.")
        || raw.hasPrefix("noMissedCalls.")
      {
        return .phone
      }
      if raw.hasPrefix("emptyContacts.") {
        return .friendship
      }
      if raw.hasPrefix("emptyCommunities.") {
        return .community
      }
      if let definition = NexiSceneCatalogV4.definition(for: storyID) {
        let props = definition.props
        if !props.isDisjoint(with: [
          .paperSheet, .paperPlane,
        ]) {
          return .paper
        }
        if !props.isDisjoint(with: [
          .inboxTray, .archiveBox, .archiveCard, .dust,
        ]) {
          return .container
        }
        if !props.isDisjoint(with: [
          .magnifier, .footprints, .questionMark, .lightbulb,
          .telescope,
        ]) {
          return .optical
        }
        if !props.isDisjoint(with: [
          .recentCard, .cloth, .thoughtBubble, .map,
          .timelineRibbon,
        ]) {
          return .memory
        }
        if !props.isDisjoint(with: [
          .speechBubble, .chatBubbles,
        ]) {
          return .message
        }
        if !props.isDisjoint(with: [
          .note, .bookmark, .pencil, .envelope, .lock,
        ]) {
          return .note
        }
        if !props.isDisjoint(with: [
          .pawTokens, .heart, .photoFrame, .paperFriend,
        ]) {
          return .friendship
        }
        if !props.isDisjoint(with: [
          .seed, .wateringCan, .musicNote, .constellation,
        ]) {
          return .community
        }
        if !props.isDisjoint(with: [
          .sparkle, .dreamGlyph, .star,
        ]) {
          return .effect
        }
        if props == [.none] { return .none }
        return .other
      }
    }

    let raw = behaviorID.rawValue.lowercased()
    if raw.contains("phone") || raw.contains("ring") { return .phone }
    if raw.contains("plane") { return .paper }
    if raw.contains("archive") { return .container }
    if raw.contains("search") { return .optical }
    if raw.contains("note") { return .note }
    if raw.contains("bubble") || raw.contains("message") {
      return .message
    }
    return .none
  }
}

struct NexiPerceptualMemoryEntryV5: Equatable, Sendable {
  let behaviorID: NexiBehaviorID
  let signature: NexiPerceptualSignatureV5
  let occurredAt: TimeInterval
}

struct NexiPerceptualHistoryV5: Equatable, Sendable {
  let capacity: Int
  private(set) var entries: [NexiPerceptualMemoryEntryV5]

  init(
    capacity: Int = 8,
    entries: [NexiPerceptualMemoryEntryV5] = []
  ) {
    self.capacity = min(max(capacity, 1), 32)
    self.entries = Array(entries.suffix(min(max(capacity, 1), 32)))
  }

  mutating func record(
    behaviorID: NexiBehaviorID,
    signature: NexiPerceptualSignatureV5,
    at timestamp: TimeInterval
  ) {
    let floor = entries.last?.occurredAt ?? 0
    let safeTimestamp = timestamp.isFinite ? max(timestamp, floor) : floor
    entries.append(
      NexiPerceptualMemoryEntryV5(
        behaviorID: behaviorID,
        signature: signature,
        occurredAt: safeTimestamp
      )
    )
    if entries.count > capacity {
      entries.removeFirst(entries.count - capacity)
    }
  }

  /// A recency-weighted perceptual penalty in 0...1. Different semantic IDs
  /// can still receive a high penalty when their visible motion is similar.
  func repeatPenalty(
    for signature: NexiPerceptualSignatureV5,
    behaviorID: NexiBehaviorID? = nil,
    at timestamp: TimeInterval
  ) -> Double {
    let lastTimestamp = entries.last?.occurredAt ?? 0
    let now = timestamp.isFinite ? max(timestamp, lastTimestamp) : lastTimestamp
    var highest = 0.0
    for (recencyIndex, entry) in entries.reversed().enumerated() {
      let age = max(0, now - entry.occurredAt)
      let timeRetention = nexiV5DecayRetention(
        elapsed: age,
        halfLife: 38
      )
      let orderRetention = pow(0.78, Double(recencyIndex))
      var similarity = signature.similarity(to: entry.signature)
      if behaviorID == entry.behaviorID {
        similarity = max(similarity, 0.98)
      }
      highest = max(
        highest,
        similarity * timeRetention * orderRetention
      )
    }
    return nexiV5Unit(highest)
  }

  func isPerceptuallyFresh(
    _ signature: NexiPerceptualSignatureV5,
    behaviorID: NexiBehaviorID? = nil,
    at timestamp: TimeInterval,
    threshold: Double = 0.58
  ) -> Bool {
    repeatPenalty(
      for: signature,
      behaviorID: behaviorID,
      at: timestamp
    ) < nexiV5Unit(threshold, fallback: 0.58)
  }
}

// MARK: - Life state and reducer

struct NexiLifeParametersV5: Equatable, Sendable {
  let emotionHalfLife: TimeInterval
  let attentionHalfLife: TimeInterval

  init(
    emotionHalfLife: TimeInterval = 12,
    attentionHalfLife: TimeInterval = 4.5
  ) {
    self.emotionHalfLife =
      emotionHalfLife.isFinite
        && emotionHalfLife > 0 ? emotionHalfLife : 12
    self.attentionHalfLife =
      attentionHalfLife.isFinite
        && attentionHalfLife > 0 ? attentionHalfLife : 4.5
  }

  static let standard = Self()
}

struct NexiLifeStateV5: Equatable, Sendable {
  fileprivate(set) var context: NexiBehaviorContext
  fileprivate(set) var affect: NexiAffectV5
  fileprivate(set) var attention: NexiAttentionV5
  fileprivate(set) var physiology: NexiPhysiologyV5
  fileprivate(set) var perceptualHistory: NexiPerceptualHistoryV5
  fileprivate(set) var laterality: NexiLateralityV5
  fileprivate(set) var lastUpdatedAt: TimeInterval
  fileprivate(set) var performedEventCount: UInt64
  fileprivate(set) var lastBehaviorID: NexiBehaviorID?
  fileprivate(set) var lastStoryID: NexiV4SceneID?

  var dominantSide: NexiLifeSideV5 { laterality.dominantSide }

  init(
    context: NexiBehaviorContext,
    seed: UInt64,
    at timestamp: TimeInterval = 0,
    historyCapacity: Int = 8
  ) {
    let safeTimestamp = timestamp.isFinite ? timestamp : 0
    let phaseSeed = seed ^ 0x4252_4541_5448_5635
    let phase = NexiLifeDeterminismV5.unit(seed: phaseSeed)
    let initialFatigue = context.mood == .sleepy ? 0.24 : 0.06
    self.context = context
    affect = .baseline(for: context.mood)
    attention = NexiAttentionV5(
      target: .environment(context.scene),
      salience: 0.20,
      acquiredAt: safeTimestamp
    )
    physiology = NexiPhysiologyV5(
      breathPhase: phase,
      breathPeriod: NexiPhysiologyV5.period(
        activation: context.energy,
        fatigue: initialFatigue
      ),
      activation: context.energy,
      fatigue: initialFatigue
    )
    perceptualHistory = NexiPerceptualHistoryV5(
      capacity: historyCapacity
    )
    laterality = NexiLateralityV5(
      dominantSide: NexiLifeDeterminismV5.dominantSide(seed: seed)
    )
    lastUpdatedAt = safeTimestamp
    performedEventCount = 0
    lastBehaviorID = nil
    lastStoryID = nil
  }
}

enum NexiLifeStimulusV5: Equatable, Sendable {
  case tick(at: TimeInterval)
  case contextChanged(NexiBehaviorContext, at: TimeInterval)
  case attentionShifted(
    target: NexiAttentionTargetV5,
    salience: Double,
    at: TimeInterval
  )
  case performed(
    event: NexiBehaviorEvent,
    storyID: NexiV4SceneID?,
    expressiveSide: NexiLifeSideV5?
  )
}

enum NexiLifeReducerV5 {
  static func reducing(
    _ state: NexiLifeStateV5,
    _ stimulus: NexiLifeStimulusV5,
    parameters: NexiLifeParametersV5 = .standard
  ) -> NexiLifeStateV5 {
    var copy = state
    reduce(&copy, stimulus, parameters: parameters)
    return copy
  }

  static func reduce(
    _ state: inout NexiLifeStateV5,
    _ stimulus: NexiLifeStimulusV5,
    parameters: NexiLifeParametersV5 = .standard
  ) {
    switch stimulus {
    case .tick(let timestamp):
      advance(&state, to: timestamp, parameters: parameters)

    case .contextChanged(let context, let timestamp):
      advance(&state, to: timestamp, parameters: parameters)
      let sceneChanged = state.context.scene != context.scene
      state.context = context
      state.affect = state.affect.blended(
        toward: .baseline(for: context.mood),
        amount: 0.10
      )
      if sceneChanged {
        state.attention = state.attention.shifted(
          to: .environment(context.scene),
          salience: 0.34,
          at: state.lastUpdatedAt
        )
      }

    case .attentionShifted(let target, let salience, let timestamp):
      advance(&state, to: timestamp, parameters: parameters)
      state.attention = state.attention.shifted(
        to: target,
        salience: salience,
        at: state.lastUpdatedAt
      )

    case .performed(let event, let explicitStoryID, let explicitSide):
      advance(&state, to: event.issuedAt, parameters: parameters)
      state.context = event.context
      let storyID =
        explicitStoryID
        ?? NexiV4SceneID(rawValue: event.behaviorID.rawValue)
      let planned = NexiLifePlannerV5.plan(
        for: event,
        storyID: storyID,
        from: state,
        at: state.lastUpdatedAt
      )
      let side = explicitSide ?? planned.expressiveSide
      let signature = NexiPerceptualSignatureV5.make(
        for: event,
        storyID: storyID,
        expressiveSide: side
      )
      state.perceptualHistory.record(
        behaviorID: event.behaviorID,
        signature: signature,
        at: state.lastUpdatedAt
      )
      state.laterality.record(side)
      state.affect = state.affect.stimulated(
        by: event.eventClass,
        mood: event.context.mood,
        storyID: storyID
      )
      state.physiology = state.physiology.stimulated(
        by: event.eventClass
      )
      let target: NexiAttentionTargetV5 =
        storyID.map {
          .story($0)
        } ?? .behavior(event.behaviorID)
      state.attention = state.attention.shifted(
        to: target,
        salience: attentionSalience(for: event.eventClass),
        at: state.lastUpdatedAt
      )
      state.performedEventCount &+= 1
      state.lastBehaviorID = event.behaviorID
      state.lastStoryID = storyID
    }
  }

  private static func advance(
    _ state: inout NexiLifeStateV5,
    to timestamp: TimeInterval,
    parameters: NexiLifeParametersV5
  ) {
    let proposed = timestamp.isFinite ? timestamp : state.lastUpdatedAt
    let now = max(state.lastUpdatedAt, proposed)
    let elapsed = now - state.lastUpdatedAt
    guard elapsed > 0 else { return }

    state.affect = state.affect.decayed(
      toward: .baseline(for: state.context.mood),
      elapsed: elapsed,
      halfLife: parameters.emotionHalfLife
    )
    state.attention = state.attention.decayed(
      elapsed: elapsed,
      halfLife: parameters.attentionHalfLife
    )
    state.physiology = state.physiology.advanced(
      by: elapsed,
      restingActivation: state.context.energy
    )
    state.lastUpdatedAt = now
  }

  private static func attentionSalience(
    for eventClass: NexiBehaviorEventClass
  ) -> Double {
    switch eventClass {
    case .micro: 0.48
    case .behavior: 0.66
    case .hero: 0.82
    case .rare: 0.94
    }
  }
}

// MARK: - Deterministic planner

struct NexiLifeCandidateV5: Equatable, Sendable {
  let event: NexiBehaviorEvent
  let storyID: NexiV4SceneID?

  init(event: NexiBehaviorEvent, storyID: NexiV4SceneID? = nil) {
    self.event = event
    self.storyID =
      storyID
      ?? NexiV4SceneID(rawValue: event.behaviorID.rawValue)
  }
}

struct NexiLifePlanV5: Equatable, Sendable {
  let candidate: NexiLifeCandidateV5
  let expressiveSide: NexiLifeSideV5
  /// Mirrors an authored dominant-side clip when true.
  let shouldMirrorDominantRig: Bool
  let signature: NexiPerceptualSignatureV5
  let perceptualRepeatPenalty: Double
  let novelty: Double
  let suitability: Double
  let breathPhaseAtStart: Double
  let amplitudeScale: Double
  let speedScale: Double
  let attentionTarget: NexiAttentionTargetV5
}

enum NexiLifePlannerV5 {
  static func plan(
    for event: NexiBehaviorEvent,
    storyID: NexiV4SceneID? = nil,
    from state: NexiLifeStateV5,
    at timestamp: TimeInterval
  ) -> NexiLifePlanV5 {
    plan(
      for: NexiLifeCandidateV5(event: event, storyID: storyID),
      from: state,
      at: timestamp
    )
  }

  static func plan(
    for candidate: NexiLifeCandidateV5,
    from state: NexiLifeStateV5,
    at timestamp: TimeInterval
  ) -> NexiLifePlanV5 {
    let event = candidate.event
    let safeTimestamp =
      timestamp.isFinite
      ? max(timestamp, state.lastUpdatedAt)
      : state.lastUpdatedAt
    let authoredProposal =
      event.variation.isMirrored
      ? state.dominantSide.opposite
      : state.dominantSide
    var side = state.laterality.preferredSide(
      proposed: authoredProposal
    )
    var signature = NexiPerceptualSignatureV5.make(
      for: event,
      storyID: candidate.storyID,
      expressiveSide: side
    )
    var penalty = state.perceptualHistory.repeatPenalty(
      for: signature,
      behaviorID: event.behaviorID,
      at: safeTimestamp
    )

    // A perceptually fresh mirror may beat the proposed side, unless a
    // two-use streak already made the lateral correction mandatory.
    if state.laterality.consecutiveUses < 2 {
      let alternative = side.opposite
      let alternativeSignature = NexiPerceptualSignatureV5.make(
        for: event,
        storyID: candidate.storyID,
        expressiveSide: alternative
      )
      let alternativePenalty = state.perceptualHistory.repeatPenalty(
        for: alternativeSignature,
        behaviorID: event.behaviorID,
        at: safeTimestamp
      )
      if alternativePenalty + 0.08 < penalty {
        side = alternative
        signature = alternativeSignature
        penalty = alternativePenalty
      }
    }

    let elapsed = safeTimestamp - state.lastUpdatedAt
    let projectedPhysiology = state.physiology.advanced(
      by: elapsed,
      restingActivation: state.context.energy
    )
    let novelty = 1 - penalty
    let energyFit =
      1
      - min(
        1,
        abs(event.context.energy - projectedPhysiology.activation)
      )
    let sceneFit = event.context.scene == state.context.scene ? 1.0 : 0.0
    let moodFit = event.context.mood == state.context.mood ? 1.0 : 0.55
    let fatigueCost =
      projectedPhysiology.fatigue
      * classLoad(event.eventClass)
    let suitability = nexiV5Unit(
      novelty * 0.60
        + energyFit * 0.16
        + sceneFit * 0.14
        + moodFit * 0.10
        - fatigueCost * 0.18
    )
    let amplitudeScale = nexiV5Clamp(
      0.91
        + state.affect.arousal * 0.10
        + novelty * 0.06
        - projectedPhysiology.fatigue * 0.08,
      to: 0.82...1.12,
      fallback: 1
    )
    let speedScale = nexiV5Clamp(
      0.94
        + projectedPhysiology.activation * 0.10
        - projectedPhysiology.fatigue * 0.07,
      to: 0.86...1.10,
      fallback: 1
    )
    let attentionTarget: NexiAttentionTargetV5 =
      candidate.storyID.map {
        .story($0)
      } ?? .behavior(event.behaviorID)

    return NexiLifePlanV5(
      candidate: candidate,
      expressiveSide: side,
      shouldMirrorDominantRig: side != state.dominantSide,
      signature: signature,
      perceptualRepeatPenalty: penalty,
      novelty: novelty,
      suitability: suitability,
      breathPhaseAtStart: projectedPhysiology.breathPhase,
      amplitudeScale: amplitudeScale,
      speedScale: speedScale,
      attentionTarget: attentionTarget
    )
  }

  static func choose(
    from candidates: [NexiLifeCandidateV5],
    state: NexiLifeStateV5,
    at timestamp: TimeInterval
  ) -> NexiLifePlanV5? {
    var best: NexiLifePlanV5?
    for candidate in candidates {
      let planned = plan(for: candidate, from: state, at: timestamp)
      guard let current = best else {
        best = planned
        continue
      }
      if isPreferred(planned, over: current) {
        best = planned
      }
    }
    return best
  }

  static func rankedPlans(
    from candidates: [NexiLifeCandidateV5],
    state: NexiLifeStateV5,
    at timestamp: TimeInterval
  ) -> [NexiLifePlanV5] {
    candidates.map {
      plan(for: $0, from: state, at: timestamp)
    }.sorted { lhs, rhs in
      isPreferred(lhs, over: rhs)
    }
  }

  private static func isPreferred(
    _ lhs: NexiLifePlanV5,
    over rhs: NexiLifePlanV5
  ) -> Bool {
    if abs(lhs.suitability - rhs.suitability) > 0.000_001 {
      return lhs.suitability > rhs.suitability
    }
    if abs(
      lhs.perceptualRepeatPenalty - rhs.perceptualRepeatPenalty
    ) > 0.000_001 {
      return lhs.perceptualRepeatPenalty
        < rhs.perceptualRepeatPenalty
    }
    let lhsID = lhs.candidate.event.behaviorID.rawValue
    let rhsID = rhs.candidate.event.behaviorID.rawValue
    if lhsID != rhsID { return lhsID < rhsID }
    return lhs.candidate.event.sequence < rhs.candidate.event.sequence
  }

  private static func classLoad(
    _ eventClass: NexiBehaviorEventClass
  ) -> Double {
    switch eventClass {
    case .micro: 0.10
    case .behavior: 0.34
    case .hero: 0.68
    case .rare: 0.92
    }
  }
}
