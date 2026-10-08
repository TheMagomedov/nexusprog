import Foundation
import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

/// Keeps inactive SwiftUI Form projections from changing the publication kind.
/// Entered poll content survives format changes; a never-edited placeholder does not.
enum FeedDraftEditing {
    static func prepare(_ draft: inout FeedDraft) {
        selectKind(draft.kind, in: &draft)
    }

    static func selectKind(_ kind: FeedPostKind, in draft: inout FeedDraft) {
        draft.kind = kind
        if kind == .poll {
            if draft.poll == nil {
                draft.poll = FeedPoll(options: [FeedPollOption(text: ""), FeedPollOption(text: "")])
            }
        } else if let poll = draft.poll, isUntouchedPlaceholder(poll) {
            // Also repairs blank placeholders persisted by the previous editor.
            draft.poll = nil
        }
    }

    static func updatePoll(_ poll: FeedPoll, expectedID: String, in draft: inout FeedDraft) {
        guard draft.kind == .poll, draft.poll?.id == expectedID, poll.id == expectedID else { return }
        draft.poll = poll
    }

    private static func isUntouchedPlaceholder(_ poll: FeedPoll) -> Bool {
        poll.question.isEmpty && poll.options.count <= 2 && poll.selectedOptionID == nil
            && poll.options.allSatisfy { $0.text.isEmpty && $0.voteCount == 0 }
    }
}

enum FeedFormattingAction: String, CaseIterable, Identifiable {
    case bold, italic, strike, quote, bullet, code, link
    var id: String { rawValue }

    func title(russian: Bool) -> String {
        switch self {
        case .bold: russian ? "Жирный" : "Bold"
        case .italic: russian ? "Курсив" : "Italic"
        case .strike: russian ? "Зачёркнутый" : "Strikethrough"
        case .quote: russian ? "Цитата" : "Quote"
        case .bullet: russian ? "Список" : "List"
        case .code: russian ? "Код" : "Code"
        case .link: russian ? "Ссылка" : "Link"
        }
    }

    var symbol: String {
        switch self {
        case .bold: "bold"
        case .italic: "italic"
        case .strike: "strikethrough"
        case .quote: "text.quote"
        case .bullet: "list.bullet"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .link: "link"
        }
    }

    /// UTF-16 ranges match UITextView, including emoji and composed characters.
    func applying(to text: String, selection: NSRange, placeholder: String) -> (text: String, selection: NSRange) {
        let source = text as NSString
        let location = min(max(0, selection.location), source.length)
        let length = min(max(0, selection.length), source.length - location)
        let range = NSRange(location: location, length: length)
        let selected = length == 0 ? placeholder : source.substring(with: range)
        let prefix: String
        let suffix: String
        switch self {
        case .bold: (prefix, suffix) = ("**", "**")
        case .italic: (prefix, suffix) = ("_", "_")
        case .strike: (prefix, suffix) = ("~~", "~~")
        case .code: (prefix, suffix) = ("`", "`")
        case .link: (prefix, suffix) = ("[", "](https://)")
        case .quote: (prefix, suffix) = (location > 0 && source.substring(to: location).last != "\n" ? "\n> " : "> ", "")
        case .bullet: (prefix, suffix) = (location > 0 && source.substring(to: location).last != "\n" ? "\n- " : "- ", "")
        }
        let value = prefix + selected + suffix
        return (source.replacingCharacters(in: range, with: value),
                NSRange(location: location + (prefix as NSString).length, length: (selected as NSString).length))
    }
}

struct FeedFormattingMenu: View {
    @Environment(\.locale) private var locale
    @Binding var text: String
    @Binding var selection: NSRange
    private var russian: Bool { locale.language.languageCode?.identifier == "ru" }

    var body: some View {
        Menu {
            ForEach(FeedFormattingAction.allCases) { action in
                Button(action.title(russian: russian), systemImage: action.symbol) {
                    let result = action.applying(to: text, selection: selection, placeholder: russian ? "Текст" : "Text")
                    text = result.text
                    selection = result.selection
                }
            }
        } label: {
            Label(russian ? "Форматирование" : "Formatting", systemImage: "textformat")
                .font(.subheadline).frame(minHeight: 44)
        }
        .accessibilityIdentifier("feed-editor-formatting")
    }
}

/// The preview and published cards use the same interpretation of the editor's text.
struct FeedFormattedText: View {
    let text: String
    var body: some View {
        let displayText = text.components(separatedBy: "\n").map { line in
            if line.hasPrefix("> ") { return "│ " + line.dropFirst(2) }
            if line.hasPrefix("- ") { return "• " + line.dropFirst(2) }
            return line
        }.joined(separator: "\n")
        let value = (try? AttributedString(markdown: displayText, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
        Text(value)
    }
}

struct FeedDraftTextEditor: View {
    @Binding var text: String
    @Binding var selection: NSRange
    let placeholder: String
    let identifier: String

    var body: some View {
        ZStack(alignment: .topLeading) {
            if text.isEmpty {
                Text(placeholder).foregroundStyle(.secondary).padding(.top, 8).allowsHitTesting(false)
            }
            #if canImport(UIKit)
            FeedNativeTextEditor(text: $text, selection: $selection, identifier: identifier)
            #else
            TextEditor(text: $text)
                .scrollContentBackground(.hidden)
                .accessibilityIdentifier(identifier)
                .onChange(of: text) { _, value in selection = NSRange(location: (value as NSString).length, length: 0) }
            #endif
        }
        .frame(minHeight: 160, maxHeight: 280)
    }
}

#if canImport(UIKit)
private struct FeedNativeTextEditor: UIViewRepresentable {
    @Binding var text: String
    @Binding var selection: NSRange
    let identifier: String

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.backgroundColor = .clear
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.textColor = .label
        view.textContainerInset = UIEdgeInsets(top: 8, left: 0, bottom: 8, right: 0)
        view.textContainer.lineFragmentPadding = 0
        view.delegate = context.coordinator
        view.accessibilityIdentifier = identifier
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.isUpdating = true
        defer { context.coordinator.isUpdating = false }
        guard view.markedTextRange == nil else { return }
        if view.text != text { view.text = text }
        let count = (text as NSString).length
        let bounded = NSRange(location: min(selection.location, count), length: min(selection.length, max(0, count - selection.location)))
        if view.selectedRange != bounded { view.selectedRange = bounded }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: FeedNativeTextEditor
        var isUpdating = false
        init(_ parent: FeedNativeTextEditor) { self.parent = parent }
        func textViewDidChange(_ textView: UITextView) {
            guard !isUpdating else { return }
            parent.text = textView.text
            parent.selection = textView.selectedRange
        }
        func textViewDidChangeSelection(_ textView: UITextView) {
            guard !isUpdating else { return }
            if parent.selection != textView.selectedRange { parent.selection = textView.selectedRange }
        }
    }
}
#endif

/// Attachment controls are shared by new posts and edits; they never resolve a
/// path supplied by the picker and never delete a file still used by a post.
struct FeedEditorMediaStrip: View {
    @Environment(\.locale) private var locale
    let store: NexusFeedStore
    @Binding var media: [FeedMedia]
    var disabled = false
    private var russian: Bool { locale.language.languageCode?.identifier == "ru" }
    var body: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(Array(media.enumerated()), id: \.element.id) { index, item in
                    VStack(spacing: 2) {
                        FeedMediaPreviewTile(store: store, media: item)
                            .frame(width: 132, height: 116).clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        HStack(spacing: 0) {
                            Button { move(item.id, by: -1) } label: { Image(systemName: "arrow.left").frame(width: 44, height: 44) }
                                .disabled(index == 0)
                                .accessibilityLabel(russian ? "Переместить вложение влево" : "Move attachment left")
                            Button(role: .destructive) { media.removeAll { $0.id == item.id } } label: { Image(systemName: "trash").frame(width: 44, height: 44) }
                                .accessibilityLabel(russian ? "Удалить вложение \(index + 1)" : "Remove attachment \(index + 1)")
                            Button { move(item.id, by: 1) } label: { Image(systemName: "arrow.right").frame(width: 44, height: 44) }
                                .disabled(index == media.count - 1)
                                .accessibilityLabel(russian ? "Переместить вложение вправо" : "Move attachment right")
                        }.buttonStyle(.plain).disabled(disabled)
                    }
                }
            }
        }.scrollIndicators(.hidden)
    }
    private func move(_ id: String, by offset: Int) {
        guard let index = media.firstIndex(where: { $0.id == id }), media.indices.contains(index + offset) else { return }
        media.swapAt(index, index + offset)
    }
}

struct FeedPollEditor: View {
    @Environment(\.locale) private var locale
    @Binding var poll: FeedPoll
    private var russian: Bool { locale.language.languageCode?.identifier == "ru" }
    var body: some View {
        TextField(russian ? "Вопрос опроса" : "Poll question", text: $poll.question, axis: .vertical)
            .font(.body.weight(.medium)).lineLimit(1...3)
            .accessibilityIdentifier("feed-compose-poll-question")
        ForEach($poll.options) { $option in
            HStack {
                TextField(russian ? "Вариант ответа" : "Answer option", text: $option.text)
                    .accessibilityIdentifier("feed-compose-poll-option-\(option.id)")
                if poll.options.count > 2 {
                    Button(role: .destructive) { poll.options.removeAll { $0.id == option.id } } label: {
                        Image(systemName: "minus.circle").frame(width: 44, height: 44)
                    }.buttonStyle(.plain).accessibilityLabel(russian ? "Удалить вариант" : "Remove option")
                }
            }
        }
        if poll.options.count < 10 {
            Button(russian ? "Добавить вариант" : "Add option", systemImage: "plus") {
                poll.options.append(FeedPollOption(text: ""))
            }.frame(minHeight: 44)
        }
    }
}

/// Uses the same body and media renderers as published posts, without exposing
/// publishing, voting or moderation actions for an unsaved draft.
struct FeedPostPreviewView: View {
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    let store: NexusFeedStore
    let author: String
    let title: String
    let text: String
    let media: [FeedMedia]
    let tags: [String]
    var poll: FeedPoll? = nil
    private var russian: Bool { locale.language.languageCode?.identifier == "ru" }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 10) {
                        FeedAvatarView(name: author, size: 36)
                        Text(author).font(.subheadline.weight(.semibold))
                    }
                    if !title.isEmpty { Text(title).font(.title3.weight(.semibold)) }
                    if !text.isEmpty { FeedFormattedText(text: text).font(.body).textSelection(.enabled) }
                    if !media.isEmpty { FeedAdaptiveMediaGrid(store: store, media: media, title: title, caption: text) }
                    if let poll {
                        Text(poll.question).font(.headline)
                        ForEach(poll.options) { option in
                            Label(option.text, systemImage: "circle")
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .padding(.horizontal, 12)
                                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                    if !tags.isEmpty { Text(tags.map { "#" + $0 }.joined(separator: "  ")).font(.subheadline).foregroundStyle(.secondary) }
                }.padding(20).frame(maxWidth: 700, alignment: .leading).frame(maxWidth: .infinity)
            }
            .background { FeedFormBackground() }
            .navigationTitle(russian ? "Предпросмотр" : "Preview").feedInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(russian ? "Готово" : "Done") { dismiss() }
                }
            }
            .accessibilityIdentifier("feed-post-preview")
        }
    }
}
