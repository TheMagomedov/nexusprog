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

    @Test("Native bar insets preserve the same screen pixel while the keyboard resizes")
    func nativeInsetsPreserveReadingPosition() {
        let anchor = ConversationKeyboardReadingAnchor(messageID: "older", top: 120, rowHeight: 100)
        let top: CGFloat = 56
        for (height, bottom): (CGFloat, CGFloat) in [(800, 80), (420, 80), (490, 140), (800, 80)] {
            let unit = anchor.normalizedAnchor(in: height, topInset: top, bottomInset: bottom)
            let restoredTop = top + unit * (height - top - bottom - anchor.rowHeight)
            #expect(abs(restoredTop - anchor.top) < 0.001)
        }
    }

    @Test("Native inset alignment also preserves the paragraph inside a tall bubble")
    func nativeInsetsPreserveTallMessageOffset() {
        let anchor = ConversationKeyboardReadingAnchor(messageID: "tall", top: -520, rowHeight: 1_600)
        for height: CGFloat in [800, 490, 420, 800] {
            let unit = anchor.normalizedAnchor(in: height, topInset: 56, bottomInset: 80)
            let restoredTop = 56 + unit * (height - 56 - 80 - anchor.rowHeight)
            #expect(abs(restoredTop - anchor.top) < 0.001)
        }
    }

    @Test("An occluded or invalid inset viewport has no usable alignment")
    func invalidNativeInsetsAreBounded() {
        let anchor = ConversationKeyboardReadingAnchor(messageID: "row", top: 60, rowHeight: 100)
        #expect(anchor.normalizedAnchor(in: 200, topInset: 90, bottomInset: 140) == 0)
        #expect(anchor.normalizedAnchor(in: 200, topInset: .nan, bottomInset: 80) == 0)
        #expect(anchor.normalizedAnchor(in: 200, topInset: 56, bottomInset: .infinity) == 0)
        #expect(anchor.normalizedAnchor(in: 200, topInset: -20, bottomInset: -10)
            == anchor.normalizedAnchor(in: 200))
    }

    @Test("alignment is bounded for unreachable positions and invalid geometry")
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
        #expect(anchor?.top == -150)
        for height: CGFloat in [400, 250, 400] {
            let unit = anchor!.normalizedAnchor(in: height)
            #expect(abs(unit * (height - 900) - (-150)) < 0.001)
        }
        #expect(ConversationKeyboardReadingAnchor.capture(
            frames: [:], viewportHeight: 400,
            topClearance: 0, bottomClearance: 0
        ) == nil)
    }

    @Test("opening and closing the keyboard preserves a paragraph deep inside a tall message")
    func preservesTallMessageReadingOffset() throws {
        let anchor = try #require(ConversationKeyboardReadingAnchor.capture(
            frames: ["long-text": CGRect(x: 0, y: -520, width: 300, height: 1_600)],
            viewportHeight: 800, topClearance: 80, bottomClearance: 80
        ))
        for height: CGFloat in [800, 490, 420, 800] {
            let restoredTop = anchor.normalizedAnchor(in: height) * (height - 1_600)
            #expect(abs(restoredTop + 520) < 0.001)
        }
    }
}
