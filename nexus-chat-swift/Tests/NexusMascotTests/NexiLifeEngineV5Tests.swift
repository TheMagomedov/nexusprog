import Foundation
import Testing

@testable import NexusMascot

@Suite("Nexi deterministic life engine V5")
struct NexiLifeEngineV5Tests {
  @Test("Life state is deterministic, normalized and Sendable")
  func deterministicInitialState() {
    let context = NexiBehaviorContext(
      scene: .emptyInbox,
      mood: .curious,
      energy: 0.64
    )
    let first = NexiLifeStateV5(
      context: context,
      seed: 0x4E45_5849_5635,
      at: 12
    )
    let second = NexiLifeStateV5(
      context: context,
      seed: 0x4E45_5849_5635,
      at: 12
    )

    Self.requireSendable(first)
    Self.requireSendable(NexiLifeReducerV5.self)
    #expect(first == second)
    #expect(first.affect == .baseline(for: .curious))
    #expect(first.attention.target == .environment(.emptyInbox))
    #expect((0..<1).contains(first.physiology.breathPhase))
    #expect((2.2...6.4).contains(first.physiology.breathPeriod))
    #expect(first.perceptualHistory.entries.isEmpty)
    #expect(first.performedEventCount == 0)
  }

  @Test("Every affect component has exact exponential half-life decay")
  func affectHalfLife() {
    let baseline = NexiAffectV5.baseline(for: .serene)
    let excited = NexiAffectV5(
      valence: 0.94,
      arousal: 0.92,
      curiosity: 0.88,
      confidence: 0.91,
      socialWarmth: 0.96
    )
    let decayed = excited.decayed(
      toward: baseline,
      elapsed: 10,
      halfLife: 10
    )

    #expect(
      Self.close(
        decayed.valence,
        (excited.valence + baseline.valence) * 0.5
      ))
    #expect(
      Self.close(
        decayed.arousal,
        (excited.arousal + baseline.arousal) * 0.5
      ))
    #expect(
      Self.close(
        decayed.curiosity,
        (excited.curiosity + baseline.curiosity) * 0.5
      ))
    #expect(
      Self.close(
        decayed.confidence,
        (excited.confidence + baseline.confidence) * 0.5
      ))
    #expect(
      Self.close(
        decayed.socialWarmth,
        (excited.socialWarmth + baseline.socialWarmth) * 0.5
      ))
    #expect(
      excited.decayed(
        toward: baseline,
        elapsed: -4,
        halfLife: 10
      ) == excited
    )
  }

  @Test("Reducer applies an emotion impulse then decays to context baseline")
  func reducerEmotionDecay() {
    let context = NexiBehaviorContext(
      scene: .noMissedCalls,
      mood: .playful,
      energy: 0.86
    )
    let baseline = NexiAffectV5.baseline(for: context.mood)
    var state = NexiLifeStateV5(context: context, seed: 91, at: 0)
    let event = Self.event(
      .zeroMissedDance,
      sequence: 1,
      context: context,
      eventClass: .rare,
      issuedAt: 0
    )

    NexiLifeReducerV5.reduce(
      &state,
      .performed(
        event: event,
        storyID: .zeroMissedDance,
        expressiveSide: nil
      )
    )
    let stimulated = state.affect
    let stimulatedDistance = stimulated.distance(to: baseline)
    #expect(stimulatedDistance > 0.01)

    NexiLifeReducerV5.reduce(&state, .tick(at: 12))
    #expect(
      Self.close(
        state.affect.distance(to: baseline),
        stimulatedDistance * 0.5,
        tolerance: 0.000_000_1
      ))
  }

  @Test("Monotonic reducer time never rewinds life or breathing")
  func monotonicTime() {
    let context = NexiBehaviorContext(
      scene: .emptyArchive,
      mood: .sleepy,
      energy: 0.18
    )
    var state = NexiLifeStateV5(context: context, seed: 7, at: 4)
    NexiLifeReducerV5.reduce(&state, .tick(at: 10))
    let phaseAtTen = state.physiology.breathPhase

    NexiLifeReducerV5.reduce(&state, .tick(at: 2))
    NexiLifeReducerV5.reduce(&state, .tick(at: .nan))

    #expect(state.lastUpdatedAt == 10)
    #expect(state.physiology.breathPhase == phaseAtTen)
  }

  @Test("Breath phase wraps smoothly and exposes authored stages")
  func breathPhase() {
    let period = NexiPhysiologyV5.period(
      activation: 0.5,
      fatigue: 0
    )
    let physiology = NexiPhysiologyV5(
      breathPhase: 0.9,
      breathPeriod: period,
      activation: 0.5,
      fatigue: 0
    )
    let advanced = physiology.advanced(
      by: period * 0.2,
      restingActivation: 0.5
    )

    #expect(
      Self.close(
        advanced.breathPhase,
        0.1,
        tolerance: 0.000_001
      ))
    #expect(
      NexiPhysiologyV5(
        breathPhase: 0.2,
        breathPeriod: 4,
        activation: 0.4,
        fatigue: 0
      ).breathStage == .inhale)
    #expect(
      NexiPhysiologyV5(
        breathPhase: 0.46,
        breathPeriod: 4,
        activation: 0.4,
        fatigue: 0
      ).breathStage == .crest)
    #expect(
      NexiPhysiologyV5(
        breathPhase: 0.7,
        breathPeriod: 4,
        activation: 0.4,
        fatigue: 0
      ).breathStage == .exhale)
    #expect(
      NexiPhysiologyV5(
        breathPhase: 0.94,
        breathPeriod: 4,
        activation: 0.4,
        fatigue: 0
      ).breathStage == .rest)
    #expect(
      Self.close(
        NexiPhysiologyV5(
          breathPhase: 0.5,
          breathPeriod: 4,
          activation: 0.4,
          fatigue: 0
        ).breathExpansion, 1))
  }

  @Test("Dominant side is stable while repeated expressive use alternates")
  func dominantSideAndAlternation() {
    let context = NexiBehaviorContext(
      scene: .emptyInbox,
      mood: .serene,
      energy: 0.58
    )
    var state = NexiLifeStateV5(
      context: context,
      seed: 0xD0A1_4E45,
      at: 0
    )
    let firstEvent = Self.event(
      .messageRehearsal,
      sequence: 1,
      context: context,
      eventClass: .behavior,
      issuedAt: 0,
      mirrored: false
    )
    let firstPlan = NexiLifePlannerV5.plan(
      for: firstEvent,
      storyID: .messageRehearsal,
      from: state,
      at: 0
    )
    #expect(firstPlan.expressiveSide == state.dominantSide)

    for sequence in 1...2 {
      let performed = Self.event(
        .messageRehearsal,
        sequence: UInt64(sequence),
        context: context,
        eventClass: .behavior,
        issuedAt: TimeInterval(sequence),
        mirrored: false
      )
      NexiLifeReducerV5.reduce(
        &state,
        .performed(
          event: performed,
          storyID: .messageRehearsal,
          expressiveSide: state.dominantSide
        )
      )
    }

    let nextEvent = Self.event(
      .emptyInboxPeek,
      sequence: 3,
      context: context,
      eventClass: .behavior,
      issuedAt: 3,
      mirrored: false
    )
    let nextPlan = NexiLifePlannerV5.plan(
      for: nextEvent,
      storyID: .emptyInboxPeek,
      from: state,
      at: 3
    )
    #expect(nextPlan.expressiveSide == state.dominantSide.opposite)
    #expect(nextPlan.shouldMirrorDominantRig)
  }

  @Test("All V4 stories produce deterministic perceptual signatures")
  func allV4StoriesAreCompatible() throws {
    let context = NexiBehaviorContext(
      scene: .emptyInbox,
      mood: .curious,
      energy: 0.62
    )
    var firstPass: [NexiPerceptualSignatureV5] = []
    var secondPass: [NexiPerceptualSignatureV5] = []

    for (index, storyID) in NexiV4SceneID.allCases.enumerated() {
      let definition = try #require(
        NexiSceneCatalogV4.definition(for: storyID)
      )
      let event = Self.event(
        storyID,
        sequence: UInt64(index + 1),
        context: context,
        eventClass: definition.tier,
        issuedAt: TimeInterval(index)
      )
      firstPass.append(
        .make(
          for: event,
          storyID: storyID,
          expressiveSide: .right
        ))
      secondPass.append(
        .make(
          for: event,
          storyID: storyID,
          expressiveSide: .right
        ))
    }

    #expect(firstPass == secondPass)
    #expect(firstPass.count == 45)
    #expect(Set(firstPass).count >= 18)
    #expect(Set(firstPass.map(\.motion)).count >= 15)
    #expect(Set(firstPass.map(\.propFamily)).count >= 9)
  }

  @Test("Perceptual history catches similar motion across semantic IDs")
  func perceptualAntiRepeat() {
    let context = NexiBehaviorContext(
      scene: .emptyCalls,
      mood: .focused,
      energy: 0.58
    )
    let buzz = Self.event(
      .phantomBuzz,
      sequence: 1,
      context: context,
      eventClass: .behavior,
      issuedAt: 0
    )
    let ring = Self.event(
      .catchTheRing,
      sequence: 2,
      context: context,
      eventClass: .behavior,
      issuedAt: 1
    )
    let clues = Self.event(
      .disappearingClues,
      sequence: 3,
      context: context,
      eventClass: .behavior,
      issuedAt: 1
    )
    let buzzSignature = NexiPerceptualSignatureV5.make(
      for: buzz,
      storyID: .phantomBuzz,
      expressiveSide: .right
    )
    let ringSignature = NexiPerceptualSignatureV5.make(
      for: ring,
      storyID: .catchTheRing,
      expressiveSide: .right
    )
    let cluesSignature = NexiPerceptualSignatureV5.make(
      for: clues,
      storyID: .disappearingClues,
      expressiveSide: .right
    )
    var history = NexiPerceptualHistoryV5(capacity: 4)
    history.record(
      behaviorID: buzz.behaviorID,
      signature: buzzSignature,
      at: 0
    )

    let similarPenalty = history.repeatPenalty(
      for: ringSignature,
      behaviorID: ring.behaviorID,
      at: 1
    )
    let differentPenalty = history.repeatPenalty(
      for: cluesSignature,
      behaviorID: clues.behaviorID,
      at: 1
    )
    #expect(buzz.behaviorID != ring.behaviorID)
    #expect(buzzSignature == ringSignature)
    #expect(similarPenalty > 0.95)
    #expect(differentPenalty < similarPenalty - 0.35)
    #expect(
      !history.isPerceptuallyFresh(
        ringSignature,
        behaviorID: ring.behaviorID,
        at: 1
      ))
    #expect(
      history.isPerceptuallyFresh(
        cluesSignature,
        behaviorID: clues.behaviorID,
        at: 1
      ))
  }

  @Test("Perceptual history is bounded, monotonic and ages naturally")
  func boundedPerceptualHistory() {
    let context = NexiBehaviorContext(
      scene: .emptyInbox,
      mood: .serene,
      energy: 0.5
    )
    var history = NexiPerceptualHistoryV5(capacity: 3)
    var lastSignature: NexiPerceptualSignatureV5?
    for index in 0..<5 {
      let event = Self.event(
        .messageRehearsal,
        sequence: UInt64(index + 1),
        context: context,
        eventClass: .behavior,
        issuedAt: TimeInterval(index)
      )
      let signature = NexiPerceptualSignatureV5.make(
        for: event,
        storyID: .messageRehearsal,
        expressiveSide: index.isMultiple(of: 2) ? .left : .right
      )
      history.record(
        behaviorID: event.behaviorID,
        signature: signature,
        at: index == 4 ? -100 : TimeInterval(index)
      )
      lastSignature = signature
    }

    #expect(history.entries.count == 3)
    #expect(history.entries.map(\.occurredAt) == [2, 3, 3])
    let signature = lastSignature!
    let immediate = history.repeatPenalty(for: signature, at: 3)
    let old = history.repeatPenalty(for: signature, at: 155)
    #expect(immediate > old)
    #expect(old < 0.1)
  }

  @Test("Planner chooses a perceptually fresh candidate deterministically")
  func plannerPrefersFreshCandidate() throws {
    let context = NexiBehaviorContext(
      scene: .emptyCalls,
      mood: .focused,
      energy: 0.58
    )
    var state = NexiLifeStateV5(context: context, seed: 204, at: 0)
    let performed = Self.event(
      .phantomBuzz,
      sequence: 1,
      context: context,
      eventClass: .behavior,
      issuedAt: 0
    )
    NexiLifeReducerV5.reduce(
      &state,
      .performed(
        event: performed,
        storyID: .phantomBuzz,
        expressiveSide: .right
      )
    )
    let similar = Self.event(
      .catchTheRing,
      sequence: 2,
      context: context,
      eventClass: .behavior,
      issuedAt: 1
    )
    let fresh = Self.event(
      .disappearingClues,
      sequence: 3,
      context: context,
      eventClass: .behavior,
      issuedAt: 1
    )
    let candidates = [
      NexiLifeCandidateV5(event: similar, storyID: .catchTheRing),
      NexiLifeCandidateV5(event: fresh, storyID: .disappearingClues),
    ]

    let first = try #require(
      NexiLifePlannerV5.choose(
        from: candidates,
        state: state,
        at: 1
      ))
    let second = try #require(
      NexiLifePlannerV5.choose(
        from: candidates.reversed(),
        state: state,
        at: 1
      ))
    #expect(first == second)
    #expect(first.candidate.event.behaviorID == fresh.behaviorID)
    #expect(first.novelty > 0.65)
    #expect((0.82...1.12).contains(first.amplitudeScale))
    #expect((0.86...1.10).contains(first.speedScale))
  }

  @Test("Attention and reducer sequences are deterministic")
  func deterministicReducerSequence() {
    let context = NexiBehaviorContext(
      scene: .emptySearch,
      mood: .curious,
      energy: 0.66
    )
    var first = NexiLifeStateV5(context: context, seed: 55, at: 0)
    var second = first
    let event = Self.event(
      .questionToIdea,
      sequence: 1,
      context: context,
      eventClass: .hero,
      issuedAt: 2
    )
    let stimuli: [NexiLifeStimulusV5] = [
      .attentionShifted(target: .viewer, salience: 1, at: 1),
      .performed(
        event: event,
        storyID: .questionToIdea,
        expressiveSide: nil
      ),
      .tick(at: 6.5),
    ]
    for stimulus in stimuli {
      NexiLifeReducerV5.reduce(&first, stimulus)
      NexiLifeReducerV5.reduce(&second, stimulus)
    }

    #expect(first == second)
    #expect(first.lastStoryID == .questionToIdea)
    #expect(first.performedEventCount == 1)
    #expect(first.attention.target == .story(.questionToIdea))
    #expect(first.attention.salience < 0.82)
    #expect(first.attention.dwellDuration(at: 6.5) == 4.5)
    #expect(first.perceptualHistory.entries.count == 1)
    let firstPlan = NexiLifePlannerV5.plan(
      for: event,
      storyID: .questionToIdea,
      from: first,
      at: 8
    )
    let secondPlan = NexiLifePlannerV5.plan(
      for: event,
      storyID: .questionToIdea,
      from: second,
      at: 8
    )
    #expect(firstPlan == secondPlan)
  }

  private static func event(
    _ storyID: NexiV4SceneID,
    sequence: UInt64,
    context: NexiBehaviorContext,
    eventClass: NexiBehaviorEventClass,
    issuedAt: TimeInterval,
    speed: Double = 1,
    amplitude: Double = 1,
    mirrored: Bool = false
  ) -> NexiBehaviorEvent {
    NexiBehaviorEvent(
      sequence: sequence,
      behaviorID: NexiBehaviorID(rawValue: storyID.rawValue),
      eventClass: eventClass,
      context: context,
      variation: NexiBehaviorVariation(
        speed: speed,
        amplitude: amplitude,
        isMirrored: mirrored
      ),
      issuedAt: issuedAt,
      suggestedRest: 1
    )
  }

  private static func close(
    _ lhs: Double,
    _ rhs: Double,
    tolerance: Double = 0.000_000_000_1
  ) -> Bool {
    abs(lhs - rhs) <= tolerance
  }

  private static func requireSendable<T: Sendable>(_: T) {}
}
