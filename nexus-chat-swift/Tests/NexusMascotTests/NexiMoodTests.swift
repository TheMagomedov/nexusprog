import Testing
@testable import NexusMascot

@Suite("Nexi mascot")
struct NexiMoodTests {
    @Test("Every semantic mood maps to unique bundled artwork")
    func everyMoodHasUniqueBundledArtwork() {
        let moods = NexiMood.allCases
        let resourceNames = moods.map(\.resourceName)

        #expect(Set(resourceNames).count == moods.count)
        for mood in moods {
            #expect(mood.hasBundledArtwork)
        }
    }

    @Test("Canonical resource mapping remains stable")
    func resourceMapping() {
        #expect(NexiMood.greeting.resourceName == "01_wave_256x256")
        #expect(NexiMood.success.resourceName == "05_thumbs_up_256x256")
        #expect(NexiMood.phone.resourceName == "07_with_phone_256x256")
        #expect(NexiMood.thinking.resourceName == "08_thinking_256x256")
        #expect(NexiMood.reading.resourceName == "13_reader_256x256")
        #expect(NexiMood.working.resourceName == "15_laptop_256x256")
        #expect(NexiMood.searching.resourceName == "17_detective_256x256")
        #expect(NexiMood.camera.resourceName == "18_photographer_256x256")
        #expect(NexiMood.sleeping.resourceName == "23_sleep_256x256")
        #expect(NexiMood.celebrating.resourceName == "28_party_256x256")
        #expect(NexiMood.surprised.resourceName == "03_surprised_256x256")
        #expect(NexiMood.privacy.resourceName == "38_shh_256x256")
        #expect(NexiMood.sending.resourceName == "40_paper_plane_256x256")
        #expect(NexiMood.exploring.resourceName == "47_telescope_256x256")
    }

    @Test("Hero greeting ships every aligned animation frame")
    func heroFramesAreBundled() {
        #expect(NexiHeroArtwork.hasBundledFrames)
        #expect(NexiHeroArtwork.resourceNames.count == 3)
        #expect(Set(NexiHeroArtwork.resourceNames).count == 3)
    }

    @Test("Hero frame blends remain normalized during overlapping gestures")
    func heroBlendIsNormalized() {
        let samples = [
            NexiHeroFrameBlend.normalized(wave: 0, blink: 0),
            NexiHeroFrameBlend.normalized(wave: 1, blink: 0),
            NexiHeroFrameBlend.normalized(wave: 0.8, blink: 0.5),
            NexiHeroFrameBlend.normalized(wave: 2, blink: 2),
            NexiHeroFrameBlend.normalized(wave: -1, blink: -1),
        ]

        for blend in samples {
            #expect(blend.base >= 0)
            #expect(blend.wave >= 0)
            #expect(blend.blink >= 0)
            #expect(
                abs(blend.base + blend.wave + blend.blink - 1)
                    < 0.000_001
            )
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

    @Test("Idle pose stays visually restrained")
    func motionBounds() {
        for mood in NexiMood.allCases {
            for sample in stride(from: 0.0, through: 10.0, by: 0.25) {
                let pose = mood.motionPose(at: sample)
                #expect(abs(pose.horizontalOffset) <= 3)
                #expect(abs(pose.verticalOffset) <= 4)
                #expect(abs(pose.rotationDegrees) <= 3)
                #expect(pose.scale >= 0.98)
                #expect(pose.scale <= 1.03)
            }
        }
    }
}
