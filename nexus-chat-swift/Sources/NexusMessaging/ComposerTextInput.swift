import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

@MainActor final class ComposerInputCommitter {
    #if canImport(UIKit)
    weak var textView: UITextView?
    func commit() {
        guard let textView, textView.markedTextRange != nil else { return }
        textView.unmarkText()
        // An explicit Send must include the final IME candidate, and clearing
        // the draft must not be undone by a later composition callback.
        (textView.delegate as? ComposerTextInput.Coordinator)?.textViewDidChange(textView)
    }
    #else
    func commit() {}
    #endif
}

#if canImport(UIKit)

/// A system text editor keeps its real selection when the custom emoji panel
/// replaces the keyboard. No selection is inferred from the length of a draft.
struct ComposerTextInput: UIViewRepresentable {
    @Binding var text: String
    @Binding var selection: NSRange?
    /// Changes only for an explicit emoji-panel edit. Native selection reports
    /// are observations, not commands to replay during a later layout pass.
    let selectionRevision: UInt64
    @Binding var isFocused: Bool
    let placeholder: String
    let isEnabled: Bool
    let maximumLines: Int
    let committer: ComposerInputCommitter
    let submit: () -> Void

    func makeUIView(context: Context) -> ComposerInputTextView {
        let view = ComposerInputTextView()
        view.delegate = context.coordinator
        view.backgroundColor = .clear
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.textColor = .label
        view.tintColor = .label
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.returnKeyType = .send
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.accessibilityIdentifier = "message-composer-field"
        committer.textView = view
        return view
    }

    func updateUIView(_ view: ComposerInputTextView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.isApplyingSwiftUIUpdate = true
        defer { context.coordinator.isApplyingSwiftUIUpdate = false }
        if isFocused || view.isFirstResponder { committer.textView = view }
        view.placeholder.text = placeholder
        view.accessibilityLabel = placeholder
        view.isEditable = isEnabled
        if view.text != text, view.markedTextRange == nil {
            view.text = text
            view.selectedRange = ComposerTextEditing.validRange(selection, in: text)
        }
        view.placeholder.isHidden = !view.text.isEmpty
        if context.coordinator.appliedSelectionRevision != selectionRevision,
           view.markedTextRange == nil {
            view.selectedRange = ComposerTextEditing.validRange(selection, in: view.text)
            context.coordinator.appliedSelectionRevision = selectionRevision
        }
        // Responder changes occur after SwiftUI finishes its update transaction.
        context.coordinator.reconcileFocus(view)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: ComposerInputTextView,
                     context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0 else { return nil }
        let lineHeight = uiView.font?.lineHeight ?? 22
        let natural = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let height = min(max(lineHeight, natural.height), lineHeight * CGFloat(maximumLines))
        let needsScrolling = natural.height > height + 1
        if uiView.isScrollEnabled != needsScrolling {
            // TextKit may report its selection while changing scroll layout.
            // Publishing that callback inside SwiftUI measurement replays an
            // intermediate caret position over a newer native keystroke.
            let wasApplying = context.coordinator.isApplyingSwiftUIUpdate
            context.coordinator.isApplyingSwiftUIUpdate = true
            uiView.isScrollEnabled = needsScrolling
            context.coordinator.isApplyingSwiftUIUpdate = wasApplying
        }
        return CGSize(width: width, height: ceil(height))
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    @MainActor final class Coordinator: NSObject, UITextViewDelegate {
        var parent: ComposerTextInput
        var isApplyingSwiftUIUpdate = false
        var appliedSelectionRevision: UInt64
        private var focusTask: Task<Void, Never>?
        init(_ parent: ComposerTextInput) {
            self.parent = parent
            self.appliedSelectionRevision = parent.selectionRevision
        }

        func reconcileFocus(_ view: UITextView) {
            focusTask?.cancel()
            guard parent.isFocused != view.isFirstResponder else { return }
            focusTask = Task { @MainActor [weak self, weak view] in
                guard !Task.isCancelled, let self, let view, view.window != nil else { return }
                if self.parent.isFocused && self.parent.isEnabled { view.becomeFirstResponder() }
                else { view.resignFirstResponder() }
            }
        }

        func textViewDidChange(_ textView: UITextView) {
            guard !isApplyingSwiftUIUpdate else { return }
            parent.selection = textView.selectedRange
            parent.text = textView.text
            (textView as? ComposerInputTextView)?.placeholder.isHidden = !textView.text.isEmpty
            textView.invalidateIntrinsicContentSize()
        }
        func textViewDidChangeSelection(_ textView: UITextView) {
            guard !isApplyingSwiftUIUpdate, textView.markedTextRange == nil else { return }
            if parent.selection != textView.selectedRange { parent.selection = textView.selectedRange }
        }
        func textViewDidBeginEditing(_ textView: UITextView) { parent.isFocused = true }
        func textViewDidEndEditing(_ textView: UITextView) { parent.isFocused = false }
        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange,
                      replacementText text: String) -> Bool {
            if text == "\n", textView.markedTextRange == nil {
                parent.submit()
                return false
            }
            return true
        }
    }
}

final class ComposerInputTextView: UITextView {
    let placeholder = UILabel()
    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        placeholder.font = .preferredFont(forTextStyle: .body)
        placeholder.adjustsFontForContentSizeCategory = true
        placeholder.textColor = .placeholderText
        placeholder.isAccessibilityElement = false
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        addSubview(placeholder)
        NSLayoutConstraint.activate([
            placeholder.leadingAnchor.constraint(equalTo: leadingAnchor),
            placeholder.topAnchor.constraint(equalTo: topAnchor),
            placeholder.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
#endif
