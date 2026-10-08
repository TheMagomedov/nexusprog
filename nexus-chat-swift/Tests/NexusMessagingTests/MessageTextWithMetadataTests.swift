import Foundation
@testable import NexusMessaging
import Testing

@Suite("Message text and metadata layout")
struct MessageTextWithMetadataTests {
    @Test("A wrapped message with a short last line shares its timestamp row")
    func shortFinalLineUsesAvailableSpace() {
        let result = placement(lastLineWidth: 88)
        #expect(result.sharesLastLine)
        #expect(result.size == CGSize(width: 250, height: 62))
        #expect(result.metadataOrigin.x >= 88 + 6)
        #expect(result.metadataOrigin.y >= 42)
        #expect(result.metadataOrigin.y + 13 <= result.size.height)
    }

    @Test("A full final line puts metadata below the text without covering it")
    func fullFinalLineKeepsDedicatedRow() {
        let result = placement(lastLineWidth: 215)
        #expect(!result.sharesLastLine)
        #expect(result.metadataOrigin.y > 62)
        #expect(result.size.height == result.metadataOrigin.y + 13)
    }

    @Test("A failed-send button keeps its actual 44-point hit region outside body text")
    func retryDoesNotOverlapTheFinalLine() {
        let result = placement(lastLineWidth: 70, metadataSize: CGSize(width: 100, height: 44))
        #expect(!result.sharesLastLine)
        #expect(result.metadataOrigin.y > 62)
        #expect(result.size.height == result.metadataOrigin.y + 44)
        #expect(result.metadataOrigin.x + 100 <= result.size.width)
    }

    @Test("Unknown metrics and RTL text always use a separate semantic trailing row")
    func uncertainOrRTLMeasurementFailsClosed() {
        let unknown = placement(lastLineWidth: nil)
        #expect(!unknown.sharesLastLine)
        #expect(unknown.metadataOrigin.y > 62)
        let rtl = placement(lastLineWidth: 50, isRightToLeft: true)
        #expect(!rtl.sharesLastLine)
        #expect(rtl.metadataOrigin.x == 0)
        #expect(rtl.metadataOrigin.y > 62)
    }

    @Test("Core Text measures a final logical line rather than averaging character count")
    func actualFinalLineMeasurement() throws {
        let short = try #require(MessageTextLineMetrics.measure(
            text: "A longer first line\nHi", width: 260, fontSize: 17
        ))
        let long = try #require(MessageTextLineMetrics.measure(
            text: "Hi\nA longer final line", width: 260, fontSize: 17
        ))
        #expect(short.lineCount == 2)
        #expect(long.lineCount == 2)
        #expect(short.lastLineWidth < long.lastLineWidth)
        #expect(short.lastLineWidth > 0)
        #expect(!short.hasRightToLeftLastLine)
    }

    @Test("Dynamic Type changes wrapping and RTL runs are detected on the final line")
    func largerTypeAndBidirectionalText() throws {
        let text = "A message that wraps at an accessible text size."
        let regular = try #require(MessageTextLineMetrics.measure(text: text, width: 220, fontSize: 17))
        let large = try #require(MessageTextLineMetrics.measure(text: text, width: 220, fontSize: 40))
        #expect(large.lineCount > regular.lineCount)
        #expect(large.lineHeight > regular.lineHeight)

        let rtl = try #require(MessageTextLineMetrics.measure(
            text: "English\nשלום עולם", width: 260, fontSize: 17
        ))
        #expect(rtl.hasRightToLeftLastLine)
        let ltr = try #require(MessageTextLineMetrics.measure(
            text: "שלום עולם\nEnglish", width: 260, fontSize: 17
        ))
        #expect(!ltr.hasRightToLeftLastLine)
    }

    @Test("Empty, unbounded and oversized input cannot trigger an unbounded measuring pass")
    func invalidMeasurementFallsBack() {
        #expect(MessageTextLineMetrics.measure(text: "", width: 100, fontSize: 17) == nil)
        #expect(MessageTextLineMetrics.measure(text: "Hello", width: .infinity, fontSize: 17) == nil)
        #expect(MessageTextLineMetrics.measure(text: "Hello", width: 0, fontSize: 17) == nil)
        #expect(MessageTextLineMetrics.measure(text: "Hello", width: 100, fontSize: .nan) == nil)
        #expect(MessageTextLineMetrics.measure(text: "Hello\n", width: 100, fontSize: 17) == nil)
        #expect(MessageTextLineMetrics.measure(text: String(repeating: "a", count: 32_769), width: 100, fontSize: 17) == nil)
    }

    private func placement(
        lastLineWidth: CGFloat?,
        metadataSize: CGSize = CGSize(width: 55, height: 13),
        isRightToLeft: Bool = false
    ) -> MessageTextMetadataPlacement {
        MessageTextMetadataPlacement.resolve(
            textSize: CGSize(width: 250, height: 62),
            metadataSize: metadataSize,
            maximumWidth: 250,
            lastLineWidth: lastLineWidth,
            lastLineHeight: 20,
            textLastBaseline: 58,
            metadataBaseline: 10,
            isRightToLeft: isRightToLeft
        )
    }
}
