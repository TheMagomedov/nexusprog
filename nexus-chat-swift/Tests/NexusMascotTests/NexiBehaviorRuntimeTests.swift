import Foundation
import Testing
@testable import NexusMascot

@Suite("Nexi behavior runtime bridge")
struct NexiBehaviorRuntimeTests {
    @Test("Every eligible V3 behavior resolves to a valid current-rig clip")
    func productionCatalogAlwaysResolves() {
        var resolvedCount = 0
        for sceneID in NexiSceneID.allCases {
            let context = NexiBehaviorRuntimeProfile.context(for: sceneID)
            let scene = NexiSceneLibrary.definition(for: sceneID)
            for definition in NexiBehaviorCatalog.standard
            where definition.matches(context) {
                let event = Self.event(
                    id: definition.id,
                    eventClass: definition.eventClass,
                    context: context
                )
                let clip = NexiBehaviorClipResolver.resolve(event, in: scene)
                if let storyboard = NexiSceneCatalogV4.definition(
                    for: definition.id
                ) {
                    #expect(clip.id == "v4.\(storyboard.id.rawValue)")
                    #expect(
                        abs(clip.duration - storyboard.duration) < 0.000_001
                    )
                } else {
                    #expect(scene.moments.contains { $0.clip.id == clip.id })
                }
                #expect(clip.validationIssues.isEmpty)
                resolvedCount += 1
            }
        }
        #expect(resolvedCount > 100)
    }

    @Test("Semantic behaviors map to their intended existing moments")
    func semanticMapping() {
        let scene = NexiSceneLibrary.definition(for: .emptySearch)
        let context = NexiBehaviorRuntimeProfile.context(for: .emptySearch)
        let cases: [(NexiBehaviorID, NexiBehaviorEventClass, String)] = [
            ("micro.eyeScan", .micro, ".earCuriosity"),
            ("behavior.lookAround", .behavior, ".earCuriosity"),
            ("behavior.stretch", .behavior, ".joyfulBounce"),
            ("behavior.friendlyWave", .behavior, ".friendlyWave"),
            ("hero.detectiveSearch", .hero, ".magnifierScan"),
            ("rare.tailSurprise", .rare, ".joyfulBounce"),
            ("rare.nexusSignature", .rare, ".friendlyWave"),
        ]

        for item in cases {
            let event = Self.event(
                id: item.0,
                eventClass: item.1,
                context: context
            )
            let clip = NexiBehaviorClipResolver.resolve(event, in: scene)
            #expect(clip.id.hasSuffix(item.2))
        }
    }

    @Test("Unknown future identifiers use class-safe fallbacks")
    func unknownBehaviorFallbacks() {
        let scene = NexiSceneLibrary.definition(for: .emptyCalls)
        let context = NexiBehaviorRuntimeProfile.context(for: .emptyCalls)
        let cases: [(NexiBehaviorEventClass, String)] = [
            (.micro, ".earCuriosity"),
            (.behavior, ".joyfulBounce"),
            (.hero, ".phoneCheck"),
            (.rare, ".friendlyWave"),
        ]

        for item in cases {
            let event = Self.event(
                id: NexiBehaviorID(
                    rawValue: "future.unknown.\(item.0.rawValue)"
                ),
                eventClass: item.0,
                context: context
            )
            let clip = NexiBehaviorClipResolver.resolve(event, in: scene)
            #expect(clip.id.hasSuffix(item.1))
        }
    }

    @Test("Runtime profiles cover all scenes with normalized energy")
    func sceneProfilesAreComplete() {
        for scene in NexiSceneID.allCases {
            let context = NexiBehaviorRuntimeProfile.context(for: scene)
            #expect(context.scene == scene)
            #expect((0...1).contains(context.energy))
        }
        #expect(
            NexiBehaviorRuntimeProfile.context(for: .emptyArchive).mood
                == .sleepy
        )
        #expect(
            NexiBehaviorRuntimeProfile.context(for: .emptyCommunities).mood
                == .playful
        )
    }

    @Test("Motion variation changes timing and directional transforms")
    func motionAdapter() throws {
        let clip = NexiClipDefinition(
            id: "test.motion",
            duration: 2,
            loop: .once,
            transformTracks: [
                NexiTransformTrack(
                    node: .root,
                    keyframes: [
                        NexiTransformKeyframe(
                            time: 0,
                            value: .identity,
                            timing: .easeOut
                        ),
                        NexiTransformKeyframe(
                            time: 1,
                            value: .offset(
                                x: 10,
                                y: -4,
                                rotation: 20,
                                scaleX: 1.2,
                                scaleY: 0.8
                            ),
                            timing: .spring
                        ),
                    ]
                ),
            ],
            opacityTracks: [
                NexiOpacityTrack(
                    node: .prop,
                    keyframes: [
                        NexiOpacityKeyframe(
                            time: 0,
                            value: 0,
                            timing: .linear
                        ),
                        NexiOpacityKeyframe(
                            time: 1,
                            value: 1,
                            timing: .linear
                        ),
                    ]
                ),
            ]
        )
        let adapted = NexiBehaviorMotionAdapter.adapt(
            clip,
            variation: NexiBehaviorVariation(
                speed: 1.25,
                amplitude: 1.2,
                isMirrored: true
            )
        )
        let value = try #require(
            adapted.transformTracks.first?.keyframes.last?.value
        )

        #expect(abs(adapted.duration - 1.6) < 0.000_001)
        #expect(abs(value.x - -12) < 0.000_001)
        #expect(abs(value.y - -4.8) < 0.000_001)
        #expect(abs(value.rotationDegrees - -24) < 0.000_001)
        #expect(abs(value.scaleX - 1.24) < 0.000_001)
        #expect(abs(value.scaleY - 0.76) < 0.000_001)
        #expect(adapted.opacityTracks == clip.opacityTracks)
        #expect(adapted.validationIssues.isEmpty)
    }

    @Test("Non-finite variation safely falls back to authored motion")
    func invalidVariationIsSafe() {
        let clip = NexiSceneLibrary.definition(for: .emptyInbox)
            .moments[1].clip
        let adapted = NexiBehaviorMotionAdapter.adapt(
            clip,
            variation: NexiBehaviorVariation(
                speed: .nan,
                amplitude: .infinity,
                isMirrored: false
            )
        )

        #expect(adapted == clip)
        #expect(adapted.validationIssues.isEmpty)
    }

    private static func event(
        id: NexiBehaviorID,
        eventClass: NexiBehaviorEventClass,
        context: NexiBehaviorContext
    ) -> NexiBehaviorEvent {
        NexiBehaviorEvent(
            sequence: 1,
            behaviorID: id,
            eventClass: eventClass,
            context: context,
            variation: NexiBehaviorVariation(
                speed: 1,
                amplitude: 1,
                isMirrored: false
            ),
            issuedAt: 0,
            suggestedRest: 1
        )
    }
}
