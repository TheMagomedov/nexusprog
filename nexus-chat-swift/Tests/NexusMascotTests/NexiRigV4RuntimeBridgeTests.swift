import Testing

@testable import NexusMascot

@Suite("Nexi V4 production/runtime bridge")
struct NexiRigV4RuntimeBridgeTests {
    @Test("All 55 logical nodes resolve to a runtime or procedural layer")
    func completeLogicalCoverage() {
        let bindings = NexiRigV4NodeID.allCases.map {
            NexiRigV4RuntimeBridge.binding(for: $0)
        }

        #expect(bindings.count == 55)
        #expect(bindings.filter { $0 == .procedural }.count == 2)
        #expect(NexiRigV4RuntimeBridge.validationIssues.isEmpty)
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

    @Test("Baked eye controls declare their composite runtime owner")
    func compositeEyeControls() {
        #expect(
            NexiRigV4RuntimeBridge.binding(for: .leftPupil)
                == .composite(.leftEye)
        )
        #expect(
            NexiRigV4RuntimeBridge.binding(for: .rightEyeHighlight)
                == .composite(.rightEye)
        )
        #expect(
            NexiRigV4RuntimeBridge.binding(for: .leftUpperLid)
                == .composite(.leftLid)
        )
    }
}
