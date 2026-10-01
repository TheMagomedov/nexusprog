import Testing
@testable import NexusMessaging

@Suite("Conversation viewport fade")
struct ConversationTimelineFadeTests {
    @Test func expandedChromeLeavesReadableCentre() {
        let bands = ConversationTimelineFadeBands(height: 240, topClearance: 90, bottomClearance: 220)
        #expect(bands.top + bands.bottom <= 0.48)
    }

    @Test func bandsFollowChromeInsteadOfFadingWholeHistory() {
        let bands = ConversationTimelineFadeBands(height: 800, topClearance: 56, bottomClearance: 72)
        #expect(bands.top == 0.08)
        #expect(bands.bottom == 0.10)
    }

    @Test func invalidMeasurementsStayBounded() {
        let empty = ConversationTimelineFadeBands(height: 0, topClearance: .infinity, bottomClearance: .nan)
        #expect(empty.top == 0 && empty.bottom == 0)
        let valid = ConversationTimelineFadeBands(height: 400, topClearance: .nan, bottomClearance: -20)
        #expect(valid.top == 0.06 && valid.bottom == 0.06)
    }
}
