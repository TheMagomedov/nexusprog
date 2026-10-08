import Foundation
import Testing
@testable import NexusFeed

@Suite("Feed editor formatting")
struct FeedFormattingTests {
    @Test("Formatting a selected composed emoji preserves adjacent text and its UTF-16 selection")
    func emojiSelection() {
        let text = "До 👨‍👩‍👧‍👦 после"
        let range = (text as NSString).range(of: "👨‍👩‍👧‍👦")
        let result = FeedFormattingAction.bold.applying(to: text, selection: range, placeholder: "Text")
        #expect(result.text == "До **👨‍👩‍👧‍👦** после")
        #expect((result.text as NSString).substring(with: result.selection) == "👨‍👩‍👧‍👦")
    }

    @Test("An empty selection inserts an editable placeholder at the caret")
    func emptySelection() {
        let result = FeedFormattingAction.link.applying(to: "A B", selection: NSRange(location: 2, length: 0), placeholder: "Link")
        #expect(result.text == "A [Link](https://)B")
        #expect((result.text as NSString).substring(with: result.selection) == "Link")
    }

    @Test("Block formatting starts a new line only where needed")
    func blockBoundary() {
        let inline = FeedFormattingAction.quote.applying(to: "Beforeselected", selection: NSRange(location: 6, length: 8), placeholder: "Text")
        #expect(inline.text == "Before\n> selected")
        let newline = FeedFormattingAction.bullet.applying(to: "Before\nselected", selection: NSRange(location: 7, length: 8), placeholder: "Text")
        #expect(newline.text == "Before\n- selected")
    }

    @Test("A stale selection cannot index beyond the edited document")
    func boundedSelection() {
        let result = FeedFormattingAction.code.applying(to: "Text", selection: NSRange(location: 90, length: 200), placeholder: "Code")
        #expect(result.text == "Text`Code`")
        #expect(result.selection == NSRange(location: 5, length: 4))
    }
}
