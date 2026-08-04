import Foundation
import Testing

@testable import NexusMascot

@Suite("Nexi V5 organic motion postprocessor")
struct NexiOrganicMotionV5Tests {
  @Test("All 45 authored stories compile into deterministic valid clips")
  func allStoriesCompile() throws {
    for definition in NexiSceneCatalogV4.standard {
      let source = Self.sourceClip(for: definition)
      let event = Self.event(for: definition)
      let first = NexiOrganicMotionV5.compile(
        source,
        event: event,
        story: definition
      )
      let second = NexiOrganicMotionV5.compile(
        source,
        event: event,
        story: definition
      )

      #expect(first == second)
      #expect(first.validationIssues.isEmpty)
      #expect(first.id == source.id)
      #expect(first.loop == source.loop)
      #expect(first.duration == source.duration / event.variation.speed)
      #expect(
        Set(first.transformTracks.map(\.node)).count
          == first.transformTracks.count)
      #expect(
        Set(first.opacityTracks.map(\.node)).count
          == first.opacityTracks.count)
    }
  }

  @Test("Eyes lead the head while ears, hair and tail follow through")
  func organicPhaseOrdering() throws {
    let definition = try Self.definition(.foldFirstPlane)
    let output = NexiOrganicMotionV5.compile(
      Self.sourceClip(for: definition),
      event: Self.event(for: definition),
      story: definition
    )

    let eye = try Self.track(.eyes, in: output).keyframes[1].time
    let head = try Self.track(.head, in: output).keyframes[1].time
    let leftEar = try Self.track(.leftEar, in: output).keyframes[1].time
    let rightEar = try Self.track(.rightEar, in: output).keyframes[1].time
    let hair = try Self.track(.hairTuft, in: output).keyframes[1].time
    let tail = try Self.track(.tail, in: output).keyframes[1].time

    #expect(eye < head)
    #expect(head < leftEar)
    #expect(leftEar < rightEar)
    #expect(rightEar < hair)
    #expect(hair < tail)
  }

  @Test("Gesture grammar creates real double, triple, orbit and juggle subbeats")
  func semanticTimelinesDiffer() throws {
    let cases: [(NexiV4SceneID, Int)] = [
      (.earRadar, 6),
      (.doubleSniff, 8),
      (.nexusConstellation, 7),
      (.messageRehearsal, 9),
      (.phoneJuggle, 10),
    ]
    var timelines: Set<[Double]> = []

    for (id, expectedCount) in cases {
      let definition = try Self.definition(id)
      let output = NexiOrganicMotionV5.compile(
        Self.sourceClip(for: definition),
        event: Self.event(for: definition),
        story: definition
      )
      let track = try Self.track(.head, in: output)
      #expect(track.keyframes.count == expectedCount)
      #expect(timelines.insert(track.keyframes.map(\.time)).inserted)
    }

    #expect(timelines.count == cases.count)
  }

  @Test("Participation masks keep quiet stories sparse and action stories full")
  func semanticParticipation() throws {
    let quiet = try Self.definition(.earRadar)
    let quietMask = NexiOrganicMotionV5.participationMask(
      event: Self.event(for: quiet),
      story: quiet
    )
    #expect(quietMask.contains(.eyes))
    #expect(quietMask.contains(.head))
    #expect(quietMask.contains(.leftEar))
    #expect(quietMask.contains(.tail))
    #expect(!quietMask.contains(.leftArm))
    #expect(!quietMask.contains(.rightArm))
    #expect(!quietMask.contains(.leftFoot))

    let active = try Self.definition(.phoneJuggle)
    let activeMask = NexiOrganicMotionV5.participationMask(
      event: Self.event(for: active),
      story: active
    )
    for node: NexiNodeID in [
      .root, .leftArm, .rightArm, .leftLeg, .rightLeg,
      .leftFoot, .rightFoot, .head, .tail,
    ] {
      #expect(activeMask.contains(node))
    }

    let quietOutput = NexiOrganicMotionV5.compile(
      Self.sourceClip(for: quiet),
      event: Self.event(for: quiet),
      story: quiet
    )
    #expect(!quietOutput.transformTracks.contains { $0.node == .leftArm })
    #expect(!quietOutput.transformTracks.contains { $0.node == .rightFoot })
  }

  @Test("Support foot stays pinned and swaps sides under semantic mirroring")
  func footPinAndMirror() throws {
    let definition = try Self.definition(.foldFirstPlane)
    let source = Self.sourceClip(for: definition)
    let normal = NexiOrganicMotionV5.compile(
      source,
      event: Self.event(for: definition, mirrored: false),
      story: definition
    )
    let mirrored = NexiOrganicMotionV5.compile(
      source,
      event: Self.event(for: definition, mirrored: true),
      story: definition
    )

    let normalLeft = try Self.track(.leftFoot, in: normal)
    let normalRight = try Self.track(.rightFoot, in: normal)
    let mirroredLeft = try Self.track(.leftFoot, in: mirrored)
    let mirroredRight = try Self.track(.rightFoot, in: mirrored)

    #expect(normalLeft.keyframes.allSatisfy { $0.value == .identity })
    #expect(normalRight.keyframes.contains { $0.value != .identity })
    #expect(mirroredRight.keyframes.allSatisfy { $0.value == .identity })
    #expect(mirroredLeft.keyframes.contains { $0.value != .identity })
  }

  @Test("Mirroring swaps semantic L/R tracks and reflects geometry once")
  func semanticMirrorSwapsTracks() throws {
    let source = Self.asymmetricSyntheticClip()
    let normalEvent = Self.syntheticEvent(
      variation: .init(speed: 1.25, amplitude: 1.2, isMirrored: false)
    )
    let mirrorEvent = Self.syntheticEvent(
      variation: .init(speed: 1.25, amplitude: 1.2, isMirrored: true)
    )
    let normal = NexiOrganicMotionV5.compile(source, event: normalEvent)
    let mirrored = NexiOrganicMotionV5.compile(source, event: mirrorEvent)

    #expect(normal.duration == source.duration / 1.25)
    #expect(mirrored.duration == normal.duration)
    try Self.expectReflected(
      Self.track(.leftArm, in: normal),
      Self.track(.rightArm, in: mirrored)
    )
    try Self.expectReflected(
      Self.track(.rightPaw, in: normal),
      Self.track(.leftPaw, in: mirrored)
    )

    let normalLeftEye = try #require(
      normal.opacityTracks.first { $0.node == .leftEye }
    )
    let mirroredRightEye = try #require(
      mirrored.opacityTracks.first { $0.node == .rightEye }
    )
    #expect(normalLeftEye.keyframes == mirroredRightEye.keyframes)
  }

  @Test("Secondary nodes retain motion after the driver has started settling")
  func asymmetricFollowThrough() throws {
    let source = Self.followThroughSyntheticClip()
    let event = Self.syntheticEvent(
      eventClass: .rare,
      variation: .init(speed: 1, amplitude: 1, isMirrored: false)
    )
    let output = NexiOrganicMotionV5.compile(source, event: event)
    let index = 6

    let eye = abs(
      try Self.track(.eyes, in: output)
        .keyframes[index].value.rotationDegrees)
    let head = abs(
      try Self.track(.head, in: output)
        .keyframes[index].value.rotationDegrees)
    let leftEar = abs(
      try Self.track(.leftEar, in: output)
        .keyframes[index].value.rotationDegrees)
    let rightEar = abs(
      try Self.track(.rightEar, in: output)
        .keyframes[index].value.rotationDegrees)
    let tail = abs(
      try Self.track(.tail, in: output)
        .keyframes[index].value.rotationDegrees)

    #expect(eye == 0)
    #expect(head > eye)
    #expect(leftEar > head)
    #expect(rightEar > leftEar)
    #expect(tail > rightEar)
  }

  @Test("Malformed source data is sanitized into a valid bounded clip")
  func sanitizesMalformedInput() {
    let duplicate = NexiTransformTrack(
      node: .head,
      keyframes: [
        .init(time: 0.4, value: .offset(x: 3), timing: .linear)
      ]
    )
    let malformed = NexiClipDefinition(
      id: "malformed",
      duration: -.infinity,
      loop: .once,
      transformTracks: [duplicate, duplicate],
      opacityTracks: [
        .init(
          node: .leftEye,
          keyframes: [
            .init(time: 0.5, value: 4, timing: .linear)
          ]
        ),
        .init(
          node: .leftEye,
          keyframes: [
            .init(time: 0.5, value: -2, timing: .linear)
          ]
        ),
      ]
    )
    let output = NexiOrganicMotionV5.compile(
      malformed,
      event: Self.syntheticEvent(
        eventClass: .micro,
        variation: .init(speed: .nan, amplitude: .nan, isMirrored: false)
      )
    )

    #expect(output.validationIssues.isEmpty)
    #expect(output.duration == 1)
    #expect(output.transformTracks.count == 1)
    #expect(output.opacityTracks.count == 1)
    #expect(
      output.opacityTracks[0].keyframes.allSatisfy {
        (0...1).contains($0.value)
      }
    )
  }

  @Test("Compiled plans remain pure Sendable values")
  func valueSemantics() throws {
    let definition = try Self.definition(.nexusConstellation)
    let event = Self.event(for: definition)
    let output = NexiOrganicMotionV5.compile(
      Self.sourceClip(for: definition),
      event: event,
      story: definition
    )
    Self.acceptSendable(output)
    Self.acceptSendable(
      NexiOrganicMotionV5.participationMask(
        event: event,
        story: definition
      )
    )
  }

  private static func definition(
    _ id: NexiV4SceneID
  ) throws -> NexiV4SceneDefinition {
    try #require(NexiSceneCatalogV4.definition(for: id))
  }

  private static func sourceClip(
    for definition: NexiV4SceneDefinition
  ) -> NexiClipDefinition {
    let scene = NexiSceneLibrary.definition(
      for: definition.context.sceneID ?? .emptyInbox
    )
    return NexiPerformanceLibraryV4.clip(for: definition, in: scene)
  }

  private static func event(
    for definition: NexiV4SceneDefinition,
    mirrored: Bool = false
  ) -> NexiBehaviorEvent {
    NexiBehaviorEvent(
      sequence: 42,
      behaviorID: definition.behaviorID,
      eventClass: definition.tier,
      context: NexiBehaviorContext(
        scene: definition.context.sceneID ?? .emptyInbox,
        mood: .curious,
        energy: 0.72
      ),
      variation: .init(
        speed: 1.08,
        amplitude: 1.06,
        isMirrored: mirrored
      ),
      issuedAt: 100,
      suggestedRest: 2
    )
  }

  private static func syntheticEvent(
    eventClass: NexiBehaviorEventClass = .hero,
    variation: NexiBehaviorVariation
  ) -> NexiBehaviorEvent {
    NexiBehaviorEvent(
      sequence: 7,
      behaviorID: "synthetic.organic",
      eventClass: eventClass,
      context: NexiBehaviorContext(
        scene: .emptyInbox,
        mood: .playful,
        energy: 0.8
      ),
      variation: variation,
      issuedAt: 10,
      suggestedRest: 1
    )
  }

  private static func asymmetricSyntheticClip() -> NexiClipDefinition {
    NexiClipDefinition(
      id: "synthetic.asymmetric",
      duration: 4,
      loop: .once,
      transformTracks: [
        syntheticTrack(.leftArm, x: -8, rotation: -24),
        syntheticTrack(.rightArm, x: 11, rotation: 31),
        syntheticTrack(.leftPaw, x: -3, rotation: -12),
        syntheticTrack(.rightPaw, x: 5, rotation: 17),
      ],
      opacityTracks: [
        NexiOpacityTrack(
          node: .leftEye,
          keyframes: [
            .init(time: 0, value: 1, timing: .linear),
            .init(time: 0.5, value: 0.3, timing: .linear),
            .init(time: 1, value: 1, timing: .linear),
          ]
        ),
        NexiOpacityTrack(
          node: .rightEye,
          keyframes: [
            .init(time: 0, value: 0.8, timing: .linear),
            .init(time: 0.5, value: 0.5, timing: .linear),
            .init(time: 1, value: 0.8, timing: .linear),
          ]
        ),
      ]
    )
  }

  private static func followThroughSyntheticClip() -> NexiClipDefinition {
    let nodes: [NexiNodeID] = [
      .eyes, .head, .leftEar, .rightEar, .tail,
    ]
    return NexiClipDefinition(
      id: "synthetic.followThrough",
      duration: 4,
      loop: .once,
      transformTracks: nodes.map { node in
        NexiTransformTrack(
          node: node,
          keyframes: [
            .init(time: 0, value: .identity, timing: .easeOut),
            .init(
              time: 0.34,
              value: .offset(rotation: 20),
              timing: .spring
            ),
            .init(time: 0.66, value: .identity, timing: .easeInOut),
            .init(time: 1, value: .identity, timing: .easeInOut),
          ]
        )
      },
      opacityTracks: []
    )
  }

  private static func syntheticTrack(
    _ node: NexiNodeID,
    x: Double,
    rotation: Double
  ) -> NexiTransformTrack {
    NexiTransformTrack(
      node: node,
      keyframes: [
        .init(time: 0, value: .identity, timing: .easeOut),
        .init(
          time: 0.34,
          value: .offset(x: x, y: -3, rotation: rotation),
          timing: .spring
        ),
        .init(time: 0.66, value: .identity, timing: .easeInOut),
        .init(time: 1, value: .identity, timing: .easeInOut),
      ]
    )
  }

  private static func track(
    _ node: NexiNodeID,
    in clip: NexiClipDefinition
  ) throws -> NexiTransformTrack {
    try #require(clip.transformTracks.first { $0.node == node })
  }

  private static func expectReflected(
    _ source: NexiTransformTrack,
    _ mirrored: NexiTransformTrack
  ) throws {
    #expect(source.keyframes.count == mirrored.keyframes.count)
    for (lhs, rhs) in zip(source.keyframes, mirrored.keyframes) {
      #expect(lhs.time == rhs.time)
      #expect(lhs.value.x == -rhs.value.x)
      #expect(lhs.value.y == rhs.value.y)
      #expect(lhs.value.rotationDegrees == -rhs.value.rotationDegrees)
      #expect(lhs.value.scaleX == rhs.value.scaleX)
      #expect(lhs.value.scaleY == rhs.value.scaleY)
    }
  }

  private static func acceptSendable<T: Sendable>(_: T) {}
}
