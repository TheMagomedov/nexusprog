import Testing
@testable import NexusDesignSystem

@Suite("Nexus motion accessibility")
struct NexusMotionTests {
    @Test("Every preset is disabled by Reduce Motion")
    func reduceMotionDisablesEveryPreset() {
        for preset in [
            NexusMotionPreset.quick,
            .standard,
            .expressive,
        ] {
            #expect(
                NexusMotion.resolved(preset, reduceMotion: true) == nil
            )
        }
        #expect(NexusLiquidMotion.press(reduceMotion: true) == nil)
        #expect(NexusLiquidMotion.morph(reduceMotion: true) == nil)
        #expect(NexusLiquidMotion.present(reduceMotion: true) == nil)
    }

    @Test("Every preset remains available without Reduce Motion")
    func presetsRemainAvailable() {
        for preset in [
            NexusMotionPreset.quick,
            .standard,
            .expressive,
        ] {
            #expect(
                NexusMotion.resolved(preset, reduceMotion: false) != nil
            )
        }
        #expect(NexusLiquidMotion.press(reduceMotion: false) != nil)
        #expect(NexusLiquidMotion.morph(reduceMotion: false) != nil)
        #expect(NexusLiquidMotion.present(reduceMotion: false) != nil)
    }

    @Test("Stagger delays are nonnegative and bounded")
    func staggerDelaysAreBounded() {
        #expect(NexusMotionStagger.delay(for: -3) == 0)
        #expect(NexusMotionStagger.delay(for: 0) == 0)
        #expect(NexusMotionStagger.delay(for: 1) == 0.035)
        #expect(NexusMotionStagger.delay(for: 100) == 0.18)
        #expect(
            NexusMotionStagger.delay(
                for: 3,
                step: 0.1,
                maximum: 0.2
            ) == 0.2
        )
    }
}
