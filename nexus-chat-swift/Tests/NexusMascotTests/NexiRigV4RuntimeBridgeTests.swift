import Testing

@testable import NexusMascot

@Suite("Nexi production/runtime bridge")
struct NexiRigV4RuntimeBridgeTests {
  @Test("All 55 logical nodes resolve to a runtime or procedural layer")
  func completeLogicalCoverage() {
    let bindings = NexiRigV4NodeID.allCases.map {
      NexiRigV4RuntimeBridge.binding(for: $0)
    }

    #expect(bindings.count == 55)
    #expect(bindings.filter { $0 == .procedural }.count == 2)
    #expect(NexiRigV4RuntimeBridge.validationIssues.isEmpty)
    #expect(NexiRigV5RuntimeBridge.validationIssues.isEmpty)
  }

  @Test("Cached V5 runtime snapshot preserves every authored node")
  func cachedV5RuntimeSnapshotIsStable() {
    let authoredNodes = NexiSceneLibrary.rig.nodes

    for _ in 0..<16 {
      #expect(NexiRigV5RuntimeBridge.validationIssues.isEmpty)
      #expect(NexiRigV5RuntimeBridge.runtimeRig.nodes == authoredNodes)
    }
  }

  @Test("Independent controls stay independent in the runtime puppet")
  func independentControls() {
    #expect(
      NexiRigV4RuntimeBridge.binding(for: .characterRoot)
        == .layer(.root)
    )
    #expect(
      NexiRigV4RuntimeBridge.binding(for: .pelvis)
        == .layer(.pelvis)
    )
    #expect(
      NexiRigV4RuntimeBridge.binding(for: .hairTuft)
        == .layer(.hairTuft)
    )
    #expect(
      NexiRigV4RuntimeBridge.binding(for: .leftFoot)
        == .layer(.leftFoot)
    )
    #expect(
      NexiRigV4RuntimeBridge.binding(for: .rightFoot)
        == .layer(.rightFoot)
    )
    #expect(
      NexiRigV4RuntimeBridge.binding(for: .tailTip)
        == .layer(.tailTip)
    )
    #expect(
      NexiRigV4RuntimeBridge.binding(for: .propRoot)
        == .layer(.prop)
    )
  }

  @Test("V5 pupils and lids resolve to independent runtime controls")
  func independentEyeControls() {
    #expect(
      NexiRigV4RuntimeBridge.binding(for: .leftPupil)
        == .layer(.leftPupil)
    )
    #expect(
      NexiRigV4RuntimeBridge.binding(for: .rightEyeHighlight)
        == .composite(.rightPupil)
    )
    #expect(
      NexiRigV4RuntimeBridge.binding(for: .leftUpperLid)
        == .layer(.leftLid)
    )
    #expect(
      NexiRigV4RuntimeBridge.binding(for: .leftLowerLid)
        == .layer(.leftLowerLid)
    )
  }
}
