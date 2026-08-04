import Foundation
import Testing

@testable import NexusMascot

@Suite("Nexi V4 procedural performance compiler")
struct NexiPerformanceLibraryV4Tests {
  @Test("All 45 storyboard IDs compile to unique valid clips")
  func allDefinitionsCompile() {
    var clipIDs: Set<String> = []

    for definition in NexiSceneCatalogV4.standard {
      let clip = Self.clip(for: definition)
      #expect(clip.validationIssues.isEmpty)
      #expect(clip.duration == definition.duration)
      #expect(clip.loop == .once)
      #expect(clip.id == "v4.\(definition.id.rawValue)")
      #expect(clipIDs.insert(clip.id).inserted)
    }

    #expect(clipIDs.count == 45)
  }

  @Test("Every performance contains the ordered five-beat motion timeline")
  func fiveBeatTimeline() {
    let requiredNodes: Set<NexiNodeID> = [
      .root, .body, .pelvis, .torso, .head, .hairTuft, .eyes,
      .leftPupil, .rightPupil, .leftEar, .rightEar, .tail, .tailTip,
      .leftLeg, .rightLeg, .leftFoot, .rightFoot,
      .leftArm, .rightArm, .leftForearm, .rightForearm,
      .leftPaw, .rightPaw, .neutralBrows, .curiousBrows,
    ]

    for definition in NexiSceneCatalogV4.standard {
      let clip = Self.clip(for: definition)
      let nodes = Set(clip.transformTracks.map(\.node))
      #expect(requiredNodes.isSubset(of: nodes))

      for track in clip.transformTracks {
        #expect(
          track.keyframes.map(\.time)
            == NexiPerformanceLibraryV4.normalizedKeyframeTimes
        )
        #expect(track.keyframes.last?.value == .identity)
      }
      for track in clip.opacityTracks {
        #expect(
          track.keyframes.map(\.time)
            == NexiPerformanceLibraryV4.normalizedKeyframeTimes
        )
      }
    }
  }

  @Test("Every compiled clip consumes its authored node and prop beats")
  func authoredStoryMotionIsConnected() throws {
    var compiledPatterns: Set<String> = []

    for definition in NexiSceneCatalogV4.standard {
      let story = try NexiStoryMotionV4.descriptor(for: definition)
      let clip = Self.clip(for: definition)
      let root = try #require(
        clip.transformTracks.first { $0.node == .root }
      )
      let rootAction = root.keyframes[3].value
      let rootImpulse = story.impulses(for: .root)[2]

      #expect(root.keyframes.map(\.time) == [0, 0.16, 0.34, 0.66, 0.84, 1])
      #expect(rootAction != .identity)
      #expect(rootImpulse.marker == .action)

      if definition.props.contains(where: { $0 != .none }) {
        let prop = try #require(
          clip.transformTracks.first { $0.node == .prop }
        )
        let opacity = try #require(
          clip.opacityTracks.first { $0.node == .prop }
        )
        #expect(prop.keyframes.count == story.propKeyframes.count + 1)
        #expect(opacity.keyframes.count == story.propKeyframes.count + 1)
        #expect(prop.keyframes.last?.value == .identity)
        #expect(opacity.keyframes.last?.value == 0)
      }

      compiledPatterns.insert(
        [
          Self.valueFingerprint(rootAction),
          story.gesture.rawValue,
          story.propTrajectory.rawValue,
        ].joined(separator: "|")
      )
    }

    #expect(compiledPatterns.count == 45)
  }

  @Test("Concrete props receive both transform and opacity choreography")
  func propChoreography() {
    for definition in NexiSceneCatalogV4.standard {
      let clip = Self.clip(for: definition)
      let expectsProp = definition.props.contains { $0 != .none }
      let transform = clip.transformTracks.first { $0.node == .prop }
      let opacity = clip.opacityTracks.first { $0.node == .prop }

      #expect((transform != nil) == expectsProp)
      #expect((opacity != nil) == expectsProp)
      if let opacity {
        #expect(opacity.keyframes.first?.value == 0)
        #expect(opacity.keyframes.last?.value == 0)
        #expect((opacity.keyframes.map(\.value).max() ?? 0) >= 0.8)
      }
    }
  }

  @Test("Every clip authors one crisp V5 mouth plus eye and brow swaps")
  func facialSwaps() {
    let requiredFaceNodes: Set<NexiNodeID> = [
      .neutralMouth, .happyMouth, .openMouth, .laughMouth,
      .grinMouth, .surpriseMouth, .poutMouth, .yawnMouth,
      .neutralBrows, .curiousBrows,
      .eyes, .closedEyes,
    ]
    let mouthNodes: [NexiNodeID] = [
      .neutralMouth, .happyMouth, .openMouth, .laughMouth,
      .grinMouth, .surpriseMouth, .poutMouth, .yawnMouth,
    ]

    for definition in NexiSceneCatalogV4.standard {
      let clip = Self.clip(for: definition)
      let faceTracks = Dictionary(
        uniqueKeysWithValues: clip.opacityTracks.map { ($0.node, $0) }
      )
      #expect(requiredFaceNodes.isSubset(of: Set(faceTracks.keys)))
      for index in NexiPerformanceLibraryV4.normalizedKeyframeTimes.indices {
        let visibleMouths = mouthNodes.reduce(Float.zero) { sum, node in
          sum + (faceTracks[node]?.keyframes[index].value ?? 0)
        }
        #expect(abs(visibleMouths - 1) < 0.000_001)
      }
      #expect(Self.hasVariation(faceTracks[.curiousBrows]))
    }
  }

  @Test("Compilation is deterministic and stable IDs vary the motion")
  func deterministicUniqueMotion() {
    var fingerprints: Set<String> = []

    for definition in NexiSceneCatalogV4.standard {
      let scene = Self.scene(for: definition)
      let first = NexiPerformanceLibraryV4.clip(
        for: definition,
        in: scene
      )
      let second = NexiPerformanceLibraryV4.clip(
        for: definition,
        in: scene
      )
      #expect(first == second)
      fingerprints.insert(Self.motionFingerprint(first))
    }

    #expect(fingerprints.count == 45)
  }

  @Test("Plane, phone, search, archive, note and bubbles stay distinct")
  func semanticFamiliesDiffer() throws {
    let cases: [(NexiV4SceneID, NexiPerformanceFamilyV4)] = [
      (.foldFirstPlane, .plane),
      (.listenBothEars, .phone),
      (.lensSweep, .search),
      (.dustyBox, .archive),
      (.carefulBookmark, .note),
      (.bubbleOrbit, .bubbles),
    ]
    var propActions: Set<String> = []

    for item in cases {
      let definition = try #require(
        NexiSceneCatalogV4.definition(for: item.0)
      )
      let scene = Self.scene(for: definition)
      #expect(
        NexiPerformanceLibraryV4.semanticFamily(
          for: definition,
          in: scene
        ) == item.1
      )
      let clip = NexiPerformanceLibraryV4.clip(
        for: definition,
        in: scene
      )
      let prop = try #require(
        clip.transformTracks.first { $0.node == .prop }
      )
      propActions.insert(Self.valueFingerprint(prop.keyframes[3].value))
    }

    #expect(propActions.count == cases.count)
  }

  private static func clip(
    for definition: NexiV4SceneDefinition
  ) -> NexiClipDefinition {
    NexiPerformanceLibraryV4.clip(
      for: definition,
      in: scene(for: definition)
    )
  }

  private static func scene(
    for definition: NexiV4SceneDefinition
  ) -> NexiSceneDefinition {
    NexiSceneLibrary.definition(
      for: definition.context.sceneID ?? .emptyInbox
    )
  }

  private static func hasVariation(
    _ track: NexiOpacityTrack?
  ) -> Bool {
    guard let track else { return false }
    return Set(track.keyframes.map(\.value)).count > 1
  }

  private static func motionFingerprint(
    _ clip: NexiClipDefinition
  ) -> String {
    [.root, .head, .eyes, .tail, .leftArm, .rightArm]
      .compactMap { node in
        clip.transformTracks.first { $0.node == node }?
          .keyframes[3].value
      }
      .map(valueFingerprint)
      .joined(separator: "|")
  }

  private static func valueFingerprint(
    _ value: NexiTransformValue
  ) -> String {
    [
      value.x, value.y, value.rotationDegrees, value.scaleX,
      value.scaleY,
    ].map { String($0) }.joined(separator: ",")
  }
}
