import Foundation
import Testing
@testable import NexusMessaging

struct ComposerTextEditingTests {
    @Test func insertsAtCaretAndReplacesSelection() {
        let inserted = ComposerTextEditing.replace("Привет мир", selection: NSRange(location: 7, length: 0), with: "🙂 ")
        #expect(inserted.text == "Привет 🙂 мир")
        #expect(inserted.selection == NSRange(location: 10, length: 0))
        let replaced = ComposerTextEditing.replace("one two", selection: NSRange(location: 4, length: 3), with: "🌍")
        #expect(replaced.text == "one 🌍")
        #expect(replaced.selection == NSRange(location: 6, length: 0))
    }
    @Test func deletesWholeGraphemeBeforeCaret() {
        for grapheme in ["👨‍👩‍👧‍👦", "🇦🇲", "e\u{301}", "👍🏽"] {
            let result = ComposerTextEditing.deleteBackward("a" + grapheme + "z", selection: NSRange(location: 1 + grapheme.utf16.count, length: 0))
            #expect(result.text == "az")
            #expect(result.selection == NSRange(location: 1, length: 0))
        }
    }
    @Test func deletesSelectionAndSafelyHandlesStaleRange() {
        #expect(ComposerTextEditing.deleteBackward("abcd", selection: NSRange(location: 1, length: 2)).text == "ad")
        #expect(ComposerTextEditing.deleteBackward("abc", selection: NSRange(location: 0, length: 0)).text == "abc")
        #expect(ComposerTextEditing.replace("ok", selection: NSRange(location: Int.max, length: 1), with: "!").text == "ok!")
    }
}
