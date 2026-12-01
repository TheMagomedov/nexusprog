import Foundation
import Testing
#if canImport(UIKit)
import SwiftUI
import UIKit
#endif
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

    #if canImport(UIKit)
    @MainActor @Test func staleRenderBetweenTwoNativeKeystrokesKeepsTheWholeDraft() {
        let prefix = "Потерянный ответ не создаёт д"
        var model = prefix
        var renderDuringEdit: (() -> Void)?
        func editor(rendering snapshot: String) -> ComposerTextInput {
            ComposerTextInput(
                text: snapshot,
                currentText: { model }, didEdit: { replacement in
                    renderDuringEdit?()
                    model = replacement
                }, selection: .constant(nil), selectionRevision: 0,
                isFocused: .constant(true), placeholder: "", isEnabled: true,
                maximumLines: 5, committer: ComposerInputCommitter(), submit: {}
            )
        }
        let oldFrame = editor(rendering: prefix)
        let field = UITextView()
        field.text = prefix
        field.selectedRange = NSRange(location: prefix.utf16.count, length: 0)
        let coordinator = oldFrame.makeCoordinator()
        field.delegate = coordinator

        renderDuringEdit = { coordinator.reconcileText(field) }
        field.insertText("у")
        renderDuringEdit = nil
        #expect(model == prefix + "у")
        coordinator.reconcileText(field)
        field.insertText("бль")
        let expected = "Потерянный ответ не создаёт дубль"
        #expect(field.text == expected)
        #expect(model == expected)

        // Sending and restoring a draft are real external model changes.
        model = ""
        coordinator.parent = editor(rendering: "")
        coordinator.reconcileText(field)
        #expect(field.text.isEmpty)
        model = "Новый черновик"
        coordinator.parent = editor(rendering: model)
        coordinator.reconcileText(field)
        #expect(field.text == model)
    }
    #endif
}
