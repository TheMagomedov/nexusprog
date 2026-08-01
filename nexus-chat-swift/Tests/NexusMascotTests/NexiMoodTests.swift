import CoreGraphics
import ImageIO
import Testing
@testable import NexusMascot

@Suite("Nexi mascot")
struct NexiMoodTests {
    @Test("Every semantic mood uses the bundled transparent rig")
    func everyMoodUsesBundledRig() {
        for mood in NexiMood.allCases {
            #expect(mood.hasBundledArtwork)
        }
    }

    @Test("Rig ships every registered animation key pose")
    func rigFramesAreBundled() {
        #expect(NexiRigArtwork.hasBundledFrames)
        #expect(NexiRigArtwork.resourceNames.count == 6)
        #expect(Set(NexiRigArtwork.resourceNames).count == 6)
    }

    @Test("Rig frames stay transparent instead of becoming avatar discs")
    func rigFramesRemainTransparent() throws {
        for frame in NexiRigFrame.allCases {
            let url = try #require(NexiRigArtwork.resourceURL(for: frame))
            let source = try #require(
                CGImageSourceCreateWithURL(url as CFURL, nil)
            )
            let image = try #require(
                CGImageSourceCreateImageAtIndex(source, 0, nil)
            )

            #expect(image.width == 512)
            #expect(image.height == 512)

            var pixels = [UInt8](
                repeating: 0,
                count: image.width * image.height * 4
            )
            let rendered = pixels.withUnsafeMutableBytes { storage -> Bool in
                guard
                    let context = CGContext(
                        data: storage.baseAddress,
                        width: image.width,
                        height: image.height,
                        bitsPerComponent: 8,
                        bytesPerRow: image.width * 4,
                        space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo
                            .premultipliedLast.rawValue
                    )
                else {
                    return false
                }
                context.draw(
                    image,
                    in: CGRect(
                        x: 0,
                        y: 0,
                        width: image.width,
                        height: image.height
                    )
                )
                return true
            }
            #expect(rendered)

            let alphaValues = stride(
                from: 3,
                to: pixels.count,
                by: 4
            ).map { pixels[$0] }
            let transparentPixels = alphaValues.filter { $0 < 8 }.count
            let opaquePixels = alphaValues.filter { $0 > 247 }.count
            let pixelCount = Double(alphaValues.count)

            #expect(Double(transparentPixels) / pixelCount > 0.45)
            #expect(Double(opaquePixels) / pixelCount < 0.50)
        }
    }

    @Test("Every semantic mood has its own animated story accent")
    func everyMoodHasUniqueStoryAccent() {
        let effects = NexiMood.allCases.map(\.particleEffect)
        #expect(effects.count == NexiMood.allCases.count)
        #expect(Set(effects).count == effects.count)
    }

    @Test("Every 60 fps motion sample has normalized frame opacity")
    func frameBlendsStayNormalized() {
        for mood in NexiMood.allCases {
            for sample in stride(from: 0.0, through: 3.6, by: 1.0 / 60.0) {
                let blend = mood.motionSample(at: sample).frameBlend
                #expect(blend.neutral >= 0)
                #expect(blend.anticipation >= 0)
                #expect(blend.bounce >= 0)
                #expect(blend.blink >= 0)
                #expect(blend.waveMid >= 0)
                #expect(blend.waveHigh >= 0)
                #expect(abs(blend.total - 1) < 0.000_001)
            }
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

    @Test("Authored motion stays inside the transparent canvas")
    func motionBounds() {
        for mood in NexiMood.allCases {
            for sample in stride(from: 0.0, through: 6.0, by: 1.0 / 30.0) {
                let pose = mood.motionPose(at: sample)
                #expect(abs(pose.horizontalOffset) <= 3)
                #expect(abs(pose.verticalOffset) <= 10)
                #expect(abs(pose.rotationDegrees) <= 3)
                #expect(pose.scaleX >= 0.95)
                #expect(pose.scaleX <= 1.04)
                #expect(pose.scaleY >= 0.94)
                #expect(pose.scaleY <= 1.06)
            }
        }
    }

    @Test("Tap reaction visits anticipation, bounce, wave and rest")
    func tapReactionHasAuthoredStoryBeats() {
        let anticipation = NexiMood.greeting.motionSample(
            at: 0,
            interactionProgress: 0.15
        )
        let bounce = NexiMood.greeting.motionSample(
            at: 0,
            interactionProgress: 0.37
        )
        let wave = NexiMood.greeting.motionSample(
            at: 0,
            interactionProgress: 0.74
        )
        let rest = NexiMood.greeting.motionSample(
            at: 0,
            interactionProgress: 1
        )

        #expect(anticipation.frameBlend.anticipation > 0.8)
        #expect(bounce.frameBlend.bounce > 0.8)
        #expect(wave.frameBlend.waveHigh > 0.8)
        #expect(rest.frameBlend.neutral == 1)
    }
}
