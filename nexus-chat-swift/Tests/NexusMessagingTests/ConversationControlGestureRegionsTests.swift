import Foundation
import Testing
@testable import NexusMessaging

@MainActor
@Suite("Conversation control gesture exclusions")
struct ConversationControlGestureRegionsTests {
    @Test func fullSeekSurfaceIsExcludedButAdjacentHistoryRemainsNavigable() {
        let regions = ConversationControlGestureRegions()
        regions.update(CGRect(x: 90, y: 400, width: 180, height: 44), for: UUID())
        #expect(regions.contains(CGPoint(x: 160, y: 402)))
        #expect(regions.contains(CGPoint(x: 160, y: 442)))
        #expect(!regions.contains(CGPoint(x: 160, y: 399)))
        #expect(!regions.contains(CGPoint(x: 271, y: 420)))
    }

    @Test func scrolledAndUnmountedControlsDoNotLeaveStaleExclusions() {
        let regions = ConversationControlGestureRegions()
        let first = UUID(), second = UUID()
        regions.update(CGRect(x: 80, y: 400, width: 180, height: 44), for: first)
        regions.update(CGRect(x: 80, y: 600, width: 180, height: 44), for: second)
        regions.update(CGRect(x: 80, y: 200, width: 180, height: 44), for: first)
        #expect(!regions.contains(CGPoint(x: 120, y: 420)))
        #expect(regions.contains(CGPoint(x: 120, y: 220)))
        regions.remove(first)
        #expect(!regions.contains(CGPoint(x: 120, y: 220)))
        #expect(regions.contains(CGPoint(x: 120, y: 620)))
        regions.update(.zero, for: second)
        #expect(!regions.contains(CGPoint(x: 120, y: 620)))
    }
}
