import Testing
@testable import NexusMascot

@Suite("Nexi V4 runtime prop resolver")
struct NexiV4RuntimePropResolverTests {
    @Test("All 45 scene identities have an explicit deterministic visual prop")
    func completeSceneMapping() {
        let expected: [NexiV4SceneID: NexiPropKind] = [
            .earRadar: .none,
            .doubleSniff: .star,
            .pawGroom: .none,
            .stretchAndShake: .none,
            .tailAmbush: .none,
            .foldFirstPlane: .paperPlane,
            .emptyInboxPeek: .archiveBox,
            .messageRehearsal: .none,
            .boomerangPlane: .paperPlane,
            .dustyBox: .archiveBox,
            .fileItNeatly: .archiveBox,
            .tailPillowNap: .sleep,
            .forgottenStar: .star,
            .lensSweep: .magnifier,
            .disappearingClues: .footprints,
            .questionToIdea: .idea,
            .telescopeSurprise: .telescope,
            .cleanSlate: .photoFrame,
            .memoryBubbles: .chatBubbles,
            .oversizedMap: .map,
            .rewindRibbon: .map,
            .listenBothEars: .phone,
            .phantomBuzz: .phone,
            .helloRehearsal: .phone,
            .phoneJuggle: .phone,
            .allCaughtCheck: .phone,
            .catchTheRing: .phone,
            .tinyHeroPose: .phone,
            .zeroMissedDance: .phone,
            .typingBubble: .chatBubbles,
            .gentleLaunch: .paperPlane,
            .whisperBubble: .chatBubbles,
            .planeLoop: .paperPlane,
            .carefulBookmark: .note,
            .saveAStar: .star,
            .noteTidy: .note,
            .littleSecret: .note,
            .wavePractice: .none,
            .friendshipTokens: .chatBubbles,
            .emptyPhotoFrame: .photoFrame,
            .paperFriendVisit: .chatBubbles,
            .bubbleOrbit: .chatBubbles,
            .chatSprouts: .wateringCan,
            .bubbleConductor: .chatBubbles,
            .nexusConstellation: .constellation,
        ]

        #expect(expected.count == 45)
        #expect(Set(expected.keys) == Set(NexiV4SceneID.allCases))
        for id in NexiV4SceneID.allCases {
            #expect(NexiV4RuntimePropResolver.resolve(id) == expected[id])
        }
    }

    @Test("Narrative edge cases keep the intended visible object")
    func keySemanticChoices() {
        #expect(
            NexiV4RuntimePropResolver.resolve(.whisperBubble)
                == .chatBubbles
        )
        #expect(
            NexiV4RuntimePropResolver.resolve(.emptyInboxPeek)
                == .archiveBox
        )
        #expect(
            NexiV4RuntimePropResolver.resolve(.cleanSlate)
                == .photoFrame
        )
        #expect(
            NexiV4RuntimePropResolver.resolve(.memoryBubbles)
                == .chatBubbles
        )
    }

    @Test("V4 prop resolution never inherits a surface fallback")
    func ignoresContextFallback() throws {
        for definition in NexiSceneCatalogV4.standard {
            let direct = NexiV4RuntimePropResolver.resolve(definition)
            let withUnrelatedFallback = NexiV4RuntimePropResolver.resolve(
                definition,
                fallback: .phone
            )
            #expect(withUnrelatedFallback == direct)
        }
    }
}
