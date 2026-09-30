import Foundation
import Testing
@testable import NexusMessaging

@Suite("Keyboard reading anchor")
struct ConversationKeyboardReadingAnchorTests {
    @Test("capture chooses the first fully visible row beyond top chrome")
    func firstFullyVisibleRow() {
        let anchor = ConversationKeyboardReadingAnchor.capture(
            frames: [
                "offscreen": CGRect(x: 0, y: -200, width: 300, height: 50),
                "partial": CGRect(x: 0, y: -20, width: 300, height: 70),
                "first": CGRect(x: 0, y: 50, width: 300, height: 100),
                "second": CGRect(x: 0, y: 150, width: 300, height: 100),
                "under-composer": CGRect(x: 0, y: 410, width: 300, height: 100),
            ],
            viewportHeight: 480,
            topClearance: 20,
            bottomClearance: 70
        )
        #expect(anchor?.messageID == "first")
        #expect(anchor?.top == 50)
        #expect(anchor?.rowHeight == 100)
    }

    @Test("resize and keyboard dismissal preserve the original vertical pixel position")
    func normalizedAlignmentPreservesTop() {
        let anchor = ConversationKeyboardReadingAnchor(
            messageID: "older-message", top: 80, rowHeight: 100
        )
        for viewportHeight: CGFloat in [800, 420, 350, 800] {
            let unit = anchor.normalizedAnchor(in: viewportHeight)
            let restoredTop = unit * (viewportHeight - anchor.rowHeight)
            #expect(abs(restoredTop - 80) < 0.001)
        }
    }

    @Test("small viewports clamp the anchor and tall media falls back to top")
    func boundedAlignment() {
        let belowViewport = ConversationKeyboardReadingAnchor(
            messageID: "row", top: 300, rowHeight: 100
        )
        #expect(belowViewport.normalizedAnchor(in: 200) == 1)
        #expect(belowViewport.normalizedAnchor(in: 100) == 0)
        #expect(belowViewport.normalizedAnchor(in: 60) == 0)
        #expect(belowViewport.normalizedAnchor(in: .nan) == 0)
        #expect(belowViewport.normalizedAnchor(in: .infinity) == 0)
    }

    @Test("a partially visible tall row remains recoverable and invalid geometry is ignored")
    func tallRowFallback() {
        let anchor = ConversationKeyboardReadingAnchor.capture(
            frames: [
                "tall": CGRect(x: 0, y: -150, width: 300, height: 900),
                "invalid": CGRect(x: 0, y: CGFloat.infinity, width: 300, height: 100),
                "zero": CGRect(x: 0, y: 0, width: 300, height: 0),
            ],
            viewportHeight: 400,
            topClearance: 0,
            bottomClearance: 0
        )
        #expect(anchor?.messageID == "tall")
        #expect(anchor?.top == 0)
        #expect(anchor?.normalizedAnchor(in: 250) == 0)
        #expect(ConversationKeyboardReadingAnchor.capture(
            frames: [:], viewportHeight: 400,
            topClearance: 0, bottomClearance: 0
        ) == nil)
    }
}
