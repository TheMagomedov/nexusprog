import CoreGraphics
import ImageIO
import Testing
@testable import NexusMascot

@Suite("Nexi layered engine")
struct NexiEngineTests {
    @Test("Layered rig is complete and structurally valid")
    func rigDefinitionIsValid() {
        let rig = NexiSceneLibrary.rig
        #expect(rig.validationIssues.isEmpty)
        #expect(rig.nodes.count >= 20)
        #expect(Set(rig.nodes.map(\.id)).count == rig.nodes.count)
        #expect(rig.nodes.contains { $0.id == .head })
        #expect(rig.nodes.contains { $0.id == .leftEar })
        #expect(rig.nodes.contains { $0.id == .rightEar })
        #expect(rig.nodes.contains { $0.id == .tail })
        #expect(rig.nodes.contains { $0.id == .leftArm })
        #expect(rig.nodes.contains { $0.id == .rightArm })
        #expect(rig.nodes.contains { $0.id == .eyes })
        #expect(rig.nodes.contains { $0.id == .closedEyes })
    }

    @Test("Every empty state owns a varied, valid scene")
    func everySceneHasAuthoredVariation() {
        #expect(NexiSceneLibrary.scenes.count == NexiSceneID.allCases.count)
        for sceneID in NexiSceneID.allCases {
            let scene = NexiSceneLibrary.definition(for: sceneID)
            #expect(scene.validationIssues.isEmpty)
            #expect(scene.intro.id.hasPrefix(sceneID.rawValue))
            #expect(scene.ambient.loop == .forever)
            #expect(scene.moments.count >= 4)
            #expect(
                Set(scene.moments.map(\.clip.id)).count
                    == scene.moments.count
            )
        }
    }

    @Test("Scene director is deterministic and avoids immediate repeats")
    func sceneDirectorSelection() {
        let scene = NexiSceneLibrary.definition(for: .emptyInbox)
        var first = NexiSceneDirector(seed: 42)
        var second = NexiSceneDirector(seed: 42)

        var firstIDs: [String] = []
        var secondIDs: [String] = []
        for _ in 0..<12 {
            firstIDs.append(first.nextMoment(from: scene).id)
            secondIDs.append(second.nextMoment(from: scene).id)
        }

        #expect(firstIDs == secondIDs)
        for pair in zip(firstIDs, firstIDs.dropFirst()) {
            #expect(pair.0 != pair.1)
        }
    }

    @Test("Idle and blink cadence is varied but bounded")
    func cadenceBounds() {
        var director = NexiSceneDirector(seed: 0x4E45_5849)
        var idleValues: Set<Int> = []
        var blinkValues: Set<Int> = []
        var gazeValues: Set<Int> = []
        for _ in 0..<40 {
            let idle = director.nextIdleDelay()
            let blink = director.nextBlinkDelay()
            let gaze = director.nextGazeDelay()
            #expect((3.2...6.8).contains(idle))
            #expect((2.2...5.2).contains(blink))
            #expect((1.5...3.8).contains(gaze))
            idleValues.insert(Int(idle * 100))
            blinkValues.insert(Int(blink * 100))
            gazeValues.insert(Int(gaze * 100))
        }
        #expect(idleValues.count > 12)
        #expect(blinkValues.count > 12)
        #expect(gazeValues.count > 12)
    }

    @Test("Both production atlases are local transparent RGBA images")
    func atlasesAreTransparent() throws {
        for name in NexiAssetCatalog.atlasNames {
            let url = try #require(
                NexiAssetCatalog.resourceURL(named: name)
            )
            let source = try #require(
                CGImageSourceCreateWithURL(url as CFURL, nil)
            )
            let image = try #require(
                CGImageSourceCreateImageAtIndex(source, 0, nil)
            )
            #expect(image.width >= 1_200)
            #expect(image.height >= 850)
            #expect(image.alphaInfo != .none)
            #expect(image.alphaInfo != .noneSkipFirst)
            #expect(image.alphaInfo != .noneSkipLast)
            let corner = try #require(
                image.cropping(
                    to: CGRect(x: 0, y: 0, width: 1, height: 1)
                )
            )

            var pixel = [UInt8](repeating: 0, count: 4)
            let rendered = pixel.withUnsafeMutableBytes { storage -> Bool in
                guard let context = CGContext(
                    data: storage.baseAddress,
                    width: 1,
                    height: 1,
                    bitsPerComponent: 8,
                    bytesPerRow: 4,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo
                        .premultipliedLast.rawValue
                ) else {
                    return false
                }
                context.draw(
                    corner,
                    in: CGRect(x: 0, y: 0, width: 1, height: 1)
                )
                return true
            }
            #expect(rendered)
            #expect(pixel[3] < 8)
        }
    }

    @Test("Playback requires every safety gate")
    func playbackPolicy() {
        #expect(NexiPlaybackPolicy.shouldAnimate(
            isVisible: true,
            sceneIsActive: true,
            reduceMotion: false,
            playAnimatedImages: true,
            lowPowerMode: false
        ))

        let blockedInputs = [
            (false, true, false, true, false),
            (true, false, false, true, false),
            (true, true, true, true, false),
            (true, true, false, false, false),
            (true, true, false, true, true),
        ]
        for input in blockedInputs {
            #expect(!NexiPlaybackPolicy.shouldAnimate(
                isVisible: input.0,
                sceneIsActive: input.1,
                reduceMotion: input.2,
                playAnimatedImages: input.3,
                lowPowerMode: input.4
            ))
        }
        #expect(!NexiPlaybackPolicy.shouldAnimate(
            isVisible: true,
            sceneIsActive: true,
            reduceMotion: false,
            playAnimatedImages: true,
            lowPowerMode: false,
            thermalConstrained: true
        ))
    }

    @Test("Playback policy separates accessibility reset from suspension")
    func playbackModes() {
        #expect(NexiPlaybackPolicy.mode(
            isVisible: true,
            sceneIsActive: true,
            reduceMotion: false,
            playAnimatedImages: true,
            lowPowerMode: false
        ) == .playing)
        #expect(NexiPlaybackPolicy.mode(
            isVisible: true,
            sceneIsActive: false,
            reduceMotion: false,
            playAnimatedImages: true,
            lowPowerMode: false
        ) == .suspended)
        #expect(NexiPlaybackPolicy.mode(
            isVisible: false,
            sceneIsActive: false,
            reduceMotion: true,
            playAnimatedImages: true,
            lowPowerMode: false
        ) == .staticPose)
        #expect(NexiPlaybackPolicy.mode(
            isVisible: true,
            sceneIsActive: true,
            reduceMotion: false,
            playAnimatedImages: false,
            lowPowerMode: false
        ) == .staticPose)
        #expect(NexiPlaybackPolicy.mode(
            isVisible: true,
            sceneIsActive: true,
            reduceMotion: false,
            playAnimatedImages: true,
            lowPowerMode: true
        ) == .staticPose)
        #expect(NexiPlaybackPolicy.mode(
            isVisible: true,
            sceneIsActive: true,
            reduceMotion: false,
            playAnimatedImages: true,
            lowPowerMode: false,
            thermalConstrained: true
        ) == .staticPose)
    }

    @Test("Resume delay protects the remainder of the current action")
    func resumeActionScheduling() {
        #expect(NexiActionSchedule.remainingDuration(
            pausedDuration: 2.4,
            deadline: nil,
            now: 100
        ) == 2.4)
        #expect(NexiActionSchedule.remainingDuration(
            pausedDuration: nil,
            deadline: 104.5,
            now: 100
        ) == 4.5)
        #expect(abs(NexiActionSchedule.delayBeforeNextMoment(
            idleDelay: 3.2,
            pausedDuration: 2.4,
            deadline: 102.4,
            now: 100
        ) - 5.6) < 0.000_001)
        #expect(NexiActionSchedule.delayBeforeNextMoment(
            idleDelay: -1,
            pausedDuration: -.infinity,
            deadline: .infinity,
            now: 100
        ) == 0)
    }

    @Test("V4 runtime atlas set excludes legacy and neutral fallback art")
    func v4RuntimeAtlasSet() {
        #expect(NexiAtlasResourceCatalog.runtimeV4AtlasIDs == [
            .v4Body,
            .v4Head,
            .v4ExpressionPaw,
            .v4PropFX,
        ])
        #expect(!NexiAtlasResourceCatalog.runtimeV4AtlasIDs.contains(.character))
        #expect(!NexiAtlasResourceCatalog.runtimeV4AtlasIDs.contains(.face))
        #expect(!NexiAtlasResourceCatalog.runtimeV4AtlasIDs.contains(.headBase))
        #expect(!NexiAtlasResourceCatalog.runtimeV4AtlasIDs.contains(.v4Neutral))
        let rigAtlases = Set(
            NexiRigV4RuntimeBridge.runtimeRig.nodes.compactMap(\.atlas)
        )
        #expect(
            rigAtlases.isSubset(
                of: NexiAtlasResourceCatalog.runtimeV4AtlasIDs
            )
        )
        #expect(
            Set(NexiAtlasID.allCases.map(
                NexiAtlasResourceCatalog.resourceName
            )) == Set(NexiAssetCatalog.atlasNames)
        )
    }
}
