import Foundation
import Testing
#if canImport(UIKit)
import UIKit
#endif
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

    @Test func aStaleRangeInsideASurrogatePairNeverSplitsTheCharacter() {
        let value = "a👩🏽‍🚀z"
        let partial = FeedFormattingAction.bold.applying(
            to: value, selection: NSRange(location: 2, length: 1), placeholder: "X")
        #expect(partial.text == "a**👩🏽‍🚀**z")
        let caret = FeedFormattingAction.italic.applying(
            to: value, selection: NSRange(location: 2, length: 0), placeholder: "X")
        #expect(caret.text == "a👩🏽‍🚀_X_z")
    }

    #if canImport(UIKit)
    @MainActor private final class Editor {
        let selection = FeedEditorSelection()
        let field = UITextView()
        var model: String
        var renderDuringEdit: (() -> Void)?
        lazy var coordinator = frame(model).makeCoordinator()

        init(_ text: String) {
            model = text
            field.text = text
            field.selectedRange = NSRange(location: text.utf16.count, length: 0)
            selection.range = field.selectedRange
            selection.field = field
            field.delegate = coordinator
        }
        func frame(_ text: String) -> FeedNativeTextEditor {
            FeedNativeTextEditor(text: text, currentText: { [unowned self] in self.model }, didEdit: { [unowned self] value in
                self.renderDuringEdit?()
                self.model = value
            }, selection: selection, request: selection.request, identifier: "feed-compose-body")
        }
        func render(_ text: String) {
            coordinator.parent = frame(text)
            coordinator.isUpdating = true
            defer { coordinator.isUpdating = false }
            coordinator.reconcile(field)
        }
    }

    @MainActor @Test func lateRenderBetweenTwoNativeEditsPreservesTextAndCaret() {
        let prefix = "Потерянный ответ не создаёт д"
        let editor = Editor(prefix)
        editor.renderDuringEdit = { editor.render(prefix) }
        editor.field.insertText("у")
        editor.renderDuringEdit = nil
        editor.render(prefix)
        editor.field.insertText("бль")
        let expected = "Потерянный ответ не создаёт дубль"
        #expect(editor.field.text == expected)
        #expect(editor.model == expected)
        editor.field.selectedRange = NSRange(location: 2, length: 0)
        editor.render(expected)
        #expect(editor.field.selectedRange == NSRange(location: 2, length: 0))
    }

    @MainActor @Test func toolbarSelectsItsFormattedUnicodeRangeExactlyOnce() {
        let editor = Editor("До 👩🏽‍🚀 после")
        let range = (editor.model as NSString).range(of: "👩🏽‍🚀")
        editor.field.selectedRange = range
        editor.coordinator.textViewDidChangeSelection(editor.field)
        editor.model = editor.selection.formatted(.bold, in: editor.model, placeholder: "Text")
        editor.render(editor.model)
        #expect(editor.field.text == "До **👩🏽‍🚀** после")
        #expect((editor.field.text as NSString).substring(with: editor.field.selectedRange) == "👩🏽‍🚀")
        editor.field.selectedRange = NSRange(location: 0, length: 0)
        editor.render(editor.model)
        #expect(editor.field.selectedRange == NSRange(location: 0, length: 0))
    }

    @MainActor @Test func newerNativeInputInvalidatesAnUnappliedFormatSelection() {
        let editor = Editor("e\u{301}")
        let formatted = editor.selection.formatted(.bold, in: editor.model, placeholder: "X")
        let delayed = editor.frame(formatted)
        editor.field.insertText("!")
        #expect(editor.selection.request == nil)
        editor.coordinator.parent = delayed
        editor.coordinator.reconcile(editor.field)
        #expect(editor.field.text == "e\u{301}!")
        editor.model = "é!"
        editor.render(editor.model)
        #expect(Array(editor.field.text.utf16) == Array(editor.model.utf16))
    }

    @MainActor @Test func compositionSurvivesRenderingAndFormattingCommitsTheVisibleCandidate() throws {
        let editor = Editor("前")
        editor.field.setMarkedText("候補", selectedRange: NSRange(location: 2, length: 0))
        let marked = try #require(editor.field.markedTextRange)
        #expect(editor.field.text(in: marked) == "候補")
        editor.render("前")
        #expect(editor.field.markedTextRange != nil)
        #expect(editor.field.text == "前候補")
        editor.model = editor.selection.formatted(.code, in: "前", placeholder: "例")
        editor.render(editor.model)
        #expect(editor.field.markedTextRange == nil)
        #expect(editor.field.text == "前候補`例`")
        #expect((editor.field.text as NSString).substring(with: editor.field.selectedRange) == "例")
    }
    #endif
}
