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
}
