import Testing
@testable import NexusMascot

@Suite("Nexi production rig V4")
struct NexiRigV4Tests {
    @Test("Production definition has 55 valid, deterministic nodes")
    func productionDefinitionIsValid() {
        let rig = NexiRigV4.production

        #expect(rig.version == 4)
        #expect(rig.nodes.count == 55)
        #expect(Set(rig.nodes.map(\.id)).count == rig.nodes.count)
        #expect(rig.validationIssues.isEmpty)
    }

    @Test("Hierarchy exposes articulated face, limbs, tail and sockets")
    func hierarchyAndSockets() {
        let rig = NexiRigV4.production

        #expect(rig.node(.stage)?.parent == nil)
        #expect(rig.node(.characterRoot)?.parent == .stage)
        #expect(rig.node(.head)?.parent == .neck)
        #expect(rig.node(.leftPupil)?.parent == .leftIris)
        #expect(rig.node(.rightEyeHighlight)?.parent == .rightPupil)
        #expect(rig.node(.leftPaw)?.parent == .leftForearm)
        #expect(rig.node(.rightFoot)?.parent == .rightShin)
        #expect(rig.node(.tailMid)?.parent == .tailBase)
        #expect(rig.node(.tailTip)?.parent == .tailMid)
        #expect(rig.node(.tailAccent)?.parent == .tailTip)

        #expect(rig.socketOwner(.headTop) == .head)
        #expect(rig.socketOwner(.gazeOrigin) == .head)
        #expect(rig.socketOwner(.leftGrip) == .leftPaw)
        #expect(rig.socketOwner(.rightGrip) == .rightPaw)
        #expect(rig.socketOwner(.leftFootContact) == .leftFoot)
        #expect(rig.socketOwner(.rightFootContact) == .rightFoot)
        #expect(rig.socketOwner(.tailTipEffect) == .tailTip)
        #expect(rig.socketOwner(.propBack) == .propBack)
        #expect(rig.socketOwner(.propFront) == .propFront)
    }

    @Test("Face catalog provides independent lids and meaningful mouth range")
    func faceAndMouthVariants() throws {
        let rig = NexiRigV4.production

        #expect(rig.faces.count == NexiRigV4FaceVariant.allCases.count)
        #expect(rig.mouths.count == NexiRigV4MouthVariant.allCases.count)

        let mischievous = try #require(
            rig.faces.first { $0.id == .mischievous }
        )
        #expect(mischievous.eyePose == .leftWink)
        #expect(mischievous.leftLidOpen < mischievous.rightLidOpen)
        #expect(mischievous.mouth == .grin)

        let yawn = try #require(rig.mouths.first { $0.id == .yawn })
        let neutral = try #require(
            rig.mouths.first { $0.id == .closedNeutral }
        )
        #expect(yawn.jawOpen > 0.9)
        #expect(yawn.showsTongue)
        #expect(neutral.jawOpen == 0)
        #expect(!neutral.showsTeeth)
    }

    @Test("Paw catalog owns separate left and right art and prop grips")
    func pawVariants() throws {
        let rig = NexiRigV4.production

        #expect(rig.paws.count == NexiRigV4PawVariant.allCases.count)
        #expect(rig.paws.allSatisfy {
            $0.leftAssetSlot != $0.rightAssetSlot
        })

        let smallGrip = try #require(
            rig.paws.first { $0.id == .gripSmall }
        )
        let wideGrip = try #require(
            rig.paws.first { $0.id == .gripWide }
        )
        #expect(smallGrip.accepts.contains(.smallProp))
        #expect(wideGrip.accepts.contains(.largeProp))
        #expect(wideGrip.gripStrength > smallGrip.gripStrength)
    }

    @Test("Channel policy layers motion and arbitrates hero actions")
    func channelPolicy() throws {
        let rig = NexiRigV4.production

        #expect(
            rig.channelRules.count == NexiRigV4Channel.allCases.count
        )
        let priorities = rig.channelRules.map(\.priority)
        #expect(priorities == priorities.sorted())

        let bind = try #require(rig.channelRule(.bindPose))
        #expect(bind.semantics == Set(NexiRigV4NodeSemantic.allCases))
        #expect(bind.reducedMotion == .essential)

        let action = try #require(rig.channelRule(.action))
        #expect(action.suspends.contains(.attention))
        #expect(action.suspends.contains(.secondary))
        #expect(action.minimumBlendDuration >= 0.12)

        let effects = try #require(rig.channelRule(.effects))
        #expect(effects.reducedMotion == .disabled)
    }

    @Test("Validator rejects malformed anchors and hierarchy cycles")
    func malformedRigIsRejected() throws {
        let source = NexiRigV4.production
        var nodes = source.nodes
        let index = try #require(
            nodes.firstIndex { $0.id == .leftForearm }
        )
        let original = nodes[index]
        nodes[index] = NexiRigV4NodeDefinition(
            id: original.id,
            parent: original.id,
            anchor: NexiRigV4Point(x: 1.2, y: original.anchor.y),
            bindPosition: original.bindPosition,
            zIndex: original.zIndex,
            side: original.side,
            semantic: original.semantic,
            assetSlot: original.assetSlot,
            sockets: original.sockets
        )

        let malformed = NexiRigV4Definition(
            version: source.version,
            nodes: nodes,
            mouths: source.mouths,
            faces: source.faces,
            paws: source.paws,
            channelRules: source.channelRules
        )

        #expect(malformed.validationIssues.contains {
            $0.contains("leftForearm has an invalid anchor")
        })
        #expect(malformed.validationIssues.contains {
            $0.contains("leftForearm cannot parent itself")
        })
        #expect(malformed.validationIssues.contains {
            $0.contains("leftForearm participates in a cycle")
        })
    }
}
