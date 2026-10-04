import Foundation
import Testing
@testable import NexusMessaging

@Suite("Conversation viewport fade")
struct ConversationTimelineFadeTests {
    @Test func readableContentStaysClearOfFloatingControls() {
        let bands = ConversationTimelineFadeBands(height: 800, topClearance: 56, bottomClearance: 72)
        #expect(abs(bands.topHiddenEnd * 800 - 56) < 0.001)
        #expect(abs(bands.topVisibleStart * 800 - 88) < 0.001)
        #expect(abs(bands.bottomVisibleEnd * 800 - 696) < 0.001)
        #expect(abs(bands.bottomHiddenStart * 800 - 728) < 0.001)
        let latestBubbleBottom = 800 - 72 - ConversationTimelineFadeBands.featherLength
        #expect(abs(bands.bottomVisibleEnd * 800 - latestBubbleBottom) < 0.001)
    }

    @Test func keyboardAndExpandedChromeKeepOrderedStops() {
        let scenarios: [(CGFloat, CGFloat, CGFloat)] = [
            (420, 56, 72), (420, 90, 200), (240, 90, 220),
        ]
        for (height, top, bottom) in scenarios {
            let bands = ConversationTimelineFadeBands(
                height: height, topClearance: top, bottomClearance: bottom)
            let stops: [CGFloat] = [0, bands.topHiddenEnd, bands.topVisibleStart,
                                   bands.bottomVisibleEnd, bands.bottomHiddenStart, 1]
            #expect(stops == stops.sorted())
            #expect(stops.allSatisfy { (0...1).contains($0) })
            if top + bottom >= height {
                #expect(!bands.hasReadableArea)
            } else {
                #expect(bands.hasReadableArea)
                #expect(bands.topVisibleStart < bands.bottomVisibleEnd)
                #expect(abs(bands.bottomHiddenStart * height - (height - bottom)) < 0.001)
            }
        }
    }

    @Test func highContrastHidesOccludedMessagesWithoutTranslucentText() {
        let bands = ConversationTimelineFadeBands(
            height: 400, topClearance: 60, bottomClearance: 100, feather: 0)
        #expect(bands.topHiddenEnd == bands.topVisibleStart)
        #expect(bands.bottomVisibleEnd == bands.bottomHiddenStart)
        #expect(bands.topHiddenEnd == 0.15)
        #expect(bands.bottomHiddenStart == 0.75)
    }

    @Test("A short message only inside a blurred edge cannot advance read receipts")
    func readReceiptsExcludeBlurredEdges() {
        let bands = ConversationTimelineFadeBands(height: 400, topClearance: 56, bottomClearance: 80)
        #expect(bands.readableBounds == 88...288)
        #expect(!bands.containsReadablePortion(of: CGRect(x: 0, y: 60, width: 180, height: 20)))
        #expect(!bands.containsReadablePortion(of: CGRect(x: 0, y: 294, width: 180, height: 20)))
        #expect(bands.containsReadablePortion(of: CGRect(x: 0, y: 120, width: 180, height: 20)))
        // A few unblurred pixels are insufficient; the same row becomes
        // readable when the existing 35% partial-row threshold is met.
        #expect(!bands.containsReadablePortion(of: CGRect(x: 0, y: 72, width: 180, height: 20)))
        #expect(bands.containsReadablePortion(of: CGRect(x: 0, y: 76, width: 180, height: 20)))
    }

    @Test("Opaque accessibility mode uses chrome clearances without reserving a nonexistent feather")
    func readableBoundsFollowAccessibilityMode() {
        let bands = ConversationTimelineFadeBands(height: 400, topClearance: 56, bottomClearance: 80, feather: 0)
        #expect(bands.readableBounds == 56...320)
        #expect(bands.containsReadablePortion(of: CGRect(x: 0, y: 60, width: 180, height: 20)))
        #expect(bands.containsReadablePortion(of: CGRect(x: 0, y: 294, width: 180, height: 20)))
        #expect(!bands.containsReadablePortion(of: CGRect(x: 0, y: 32, width: 180, height: 20)))
        #expect(!bands.containsReadablePortion(of: CGRect(x: 0, y: 320, width: 180, height: 20)))
    }

    @Test func invalidMeasurementsStayBounded() {
        let empty = ConversationTimelineFadeBands(
            height: 0, topClearance: CGFloat.infinity, bottomClearance: CGFloat.nan)
        #expect(empty.topHiddenEnd == 0 && empty.bottomHiddenStart == 1)
        let valid = ConversationTimelineFadeBands(height: 400, topClearance: CGFloat.nan, bottomClearance: -20)
        #expect(valid.topHiddenEnd == 0 && valid.bottomHiddenStart == 1)
        #expect(valid.topVisibleStart == 0.08 && valid.bottomVisibleEnd == 0.92)
        let row = CGRect(x: 0, y: 100, width: 180, height: 20)
        #expect(!empty.containsReadablePortion(of: row))
        let obscured = ConversationTimelineFadeBands(height: 200, topClearance: 90, bottomClearance: 140)
        #expect(obscured.readableBounds == nil && !obscured.containsReadablePortion(of: row))
    }
}
