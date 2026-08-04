import Foundation
import Testing

@testable import NexusMascot

@Suite("Nexi V4 authored story motion")
struct NexiStoryMotionV4Tests {
  @Test("All 45 IDs have exhaustive unique authored descriptors")
  func exhaustiveUniqueDescriptors() throws {
    var gestures: Set<NexiStoryGestureV4> = []
    var signatures: Set<String> = []
    var physicalPatterns: Set<String> = []

    for definition in NexiSceneCatalogV4.standard {
      let descriptor = try NexiStoryMotionV4.descriptor(for: definition)
      #expect(descriptor.sceneID == definition.id)
      #expect(descriptor.validationIssues.isEmpty)
      #expect(gestures.insert(descriptor.gesture).inserted)
      #expect(signatures.insert(descriptor.signature).inserted)
      #expect(physicalPatterns.insert(Self.motionPattern(descriptor)).inserted)
    }

    #expect(gestures.count == 45)
    #expect(gestures == Set(NexiStoryGestureV4.allCases))
    #expect(signatures.count == 45)
    #expect(physicalPatterns.count == 45)
  }

  @Test("Descriptors consume ordered beat markers, not localized cue text")
  func markersNotCueText() throws {
    let original = try #require(
      NexiSceneCatalogV4.definition(for: .boomerangPlane)
    )
    let baseline = try NexiStoryMotionV4.descriptor(for: original)
    let relocalized = Self.copy(
      original,
      beats: original.beats.enumerated().map { index, beat in
        NexiV4Beat(
          marker: beat.marker,
          cue: "Completely different localized cue \(index)"
        )
      }
    )
    #expect(
      try NexiStoryMotionV4.descriptor(for: relocalized) == baseline
    )

    var wrongOrder = original.beats
    wrongOrder.swapAt(1, 2)
    let invalid = Self.copy(original, beats: wrongOrder)
    let actualMarkers = wrongOrder.map(\.marker)
    #expect(
      throws: NexiStoryMotionErrorV4.invalidBeatMarkers(
        sceneID: original.id,
        actual: actualMarkers
      )
    ) {
      try NexiStoryMotionV4.descriptor(for: invalid)
    }
  }

  @Test("Every descriptor exposes five deterministic per-node impulses")
  func nodeImpulseAPI() throws {
    for definition in NexiSceneCatalogV4.standard {
      let first = try NexiStoryMotionV4.descriptor(for: definition)
      let second = try NexiStoryMotionV4.descriptor(for: definition)
      #expect(first == second)

      for node in NexiNodeID.allCases {
        let impulses = first.impulses(for: node)
        #expect(impulses.count == 5)
        #expect(impulses.map(\.marker) == NexiV4BeatMarker.standardOrder)
        #expect(
          impulses.map(\.normalizedTime)
            == NexiStoryMotionV4.normalizedBeatTimes
        )
        #expect(
          impulses.allSatisfy {
            $0.multiplier.isFinite && $0.x.isFinite && $0.y.isFinite
              && $0.rotationDegrees.isFinite && $0.scaleDelta.isFinite
          }
        )
        for impulse in impulses {
          #expect(
            first.beatMultiplier(for: node, at: impulse.marker)
              == impulse.multiplier
          )
        }
      }

      for beat in first.beats {
        let accent = try #require(
          first.impulses(for: beat.accentNode).first {
            $0.marker == beat.marker
          }
        )
        #expect(accent.isAccent)
        #expect(accent.multiplier > 0)
      }
    }
  }

  @Test("Each concrete story prop owns a five-beat semantic trajectory")
  func authoredPropTrajectories() throws {
    var concreteStyles: Set<NexiStoryPropTrajectoryV4> = []
    var concretePaths: Set<String> = []
    var storiesWithoutProps = 0

    for definition in NexiSceneCatalogV4.standard {
      let descriptor = try NexiStoryMotionV4.descriptor(for: definition)
      let hasConcreteProp = definition.props.contains { $0 != .none }

      if hasConcreteProp {
        #expect(descriptor.propTrajectory != .none)
        #expect(descriptor.propKeyframes.count == 5)
        #expect(
          descriptor.propKeyframes.map(\.marker)
            == NexiV4BeatMarker.standardOrder
        )
        #expect(
          descriptor.propKeyframes.map(\.normalizedTime)
            == NexiStoryMotionV4.normalizedBeatTimes
        )
        #expect(concreteStyles.insert(descriptor.propTrajectory).inserted)
        #expect(
          concretePaths.insert(Self.propPattern(descriptor)).inserted
        )
      } else {
        storiesWithoutProps += 1
        #expect(descriptor.propTrajectory == .none)
        #expect(descriptor.propKeyframes.isEmpty)
      }
    }

    #expect(storiesWithoutProps == 6)
    #expect(concreteStyles.count == 39)
    #expect(concretePaths.count == 39)
    #expect(
      concreteStyles
        == Set(NexiStoryPropTrajectoryV4.allCases.filter { $0 != .none })
    )
  }

  @Test("Beat fields are finite, bounded and visibly authored")
  func beatFieldContracts() throws {
    for definition in NexiSceneCatalogV4.standard {
      let descriptor = try NexiStoryMotionV4.descriptor(for: definition)
      #expect(descriptor.beats.count == 5)
      #expect(
        Set(descriptor.beats.map(\.intensity)).count >= 4
      )
      #expect(
        Set(descriptor.beats.map(\.accentNode)).count >= 3
      )
      #expect(
        descriptor.beats.allSatisfy {
          (0...1.5).contains($0.intensity)
            && (-1.5...1.5).contains($0.direction)
            && (-1.5...1.5).contains($0.vertical)
            && abs($0.rotationDegrees) <= 40
        }
      )
    }
  }

  @Test("Motion values remain Sendable pure data")
  func valueSemantics() throws {
    let definition = try #require(
      NexiSceneCatalogV4.definition(for: .nexusConstellation)
    )
    let descriptor = try NexiStoryMotionV4.descriptor(for: definition)
    Self.acceptSendable(descriptor)
    Self.acceptSendable(descriptor.beats)
    Self.acceptSendable(descriptor.impulses(for: .tail))
    Self.acceptSendable(descriptor.propKeyframes)
  }

  private static func copy(
    _ source: NexiV4SceneDefinition,
    beats: [NexiV4Beat]
  ) -> NexiV4SceneDefinition {
    NexiV4SceneDefinition(
      id: source.id,
      context: source.context,
      tier: source.tier,
      duration: source.duration,
      props: source.props,
      faceSequence: source.faceSequence,
      beats: beats
    )
  }

  private static func motionPattern(
    _ descriptor: NexiStoryMotionDescriptorV4
  ) -> String {
    descriptor.beats.map {
      [
        String($0.intensity), String($0.direction), String($0.vertical),
        String($0.rotationDegrees), $0.accentNode.rawValue,
      ].joined(separator: ":")
    }.joined(separator: "|")
  }

  private static func propPattern(
    _ descriptor: NexiStoryMotionDescriptorV4
  ) -> String {
    descriptor.propKeyframes.map {
      [
        String($0.x), String($0.y), String($0.rotationDegrees),
        String($0.scale), String($0.opacity),
      ].joined(separator: ":")
    }.joined(separator: "|")
  }

  private static func acceptSendable<T: Sendable>(_: T) {}
}
