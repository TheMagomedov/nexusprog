import Foundation
import NexusDesignSystem
import NexusDomain
import SwiftUI

public struct ChatListStoryState: Equatable, Sendable {
    public let hasUnviewed: Bool
    public let viewedSegments: [Bool]

    public init(hasUnviewed: Bool, viewedSegments: [Bool] = []) {
        self.hasUnviewed = hasUnviewed
        self.viewedSegments = Array(viewedSegments.prefix(100))
    }
}

/// A read-only, already authorized cache projection. Producing these values
/// must never start a conversation, download history, or mark messages read.
public struct ChatListPreviewMessage: Identifiable, Equatable, Sendable {
    public let id: String
    public let text: String
    public let isOutgoing: Bool

    public init(id: String, text: String, isOutgoing: Bool = false) {
        self.id = id
        self.text = String(text.prefix(512))
        self.isOutgoing = isOutgoing
    }
}

struct ChatListSearchSegment: Equatable, Sendable {
    let text: String
    let isMatch: Bool
}

enum ChatListSearchPresentation {
    /// Character-based clipping preserves composed emoji and non-Latin text.
    /// The subtitle is centered around its first match, not its unrelated start.
    static func snippet(_ text: String, query: String, limit: Int = 200) -> String {
        let text = normalizedText(text)
        let limit = max(16, min(512, limit))
        guard text.count > limit else { return text }
        let matches = ranges(in: text, query: query)
        let first = matches.first.map { text.distance(from: text.startIndex, to: $0.lowerBound) } ?? 0
        let start = max(0, min(first - 36, text.count - limit))
        let lower = text.index(text.startIndex, offsetBy: start)
        let upper = text.index(lower, offsetBy: limit, limitedBy: text.endIndex) ?? text.endIndex
        return (start > 0 ? "…" : "") + text[lower..<upper] + (upper < text.endIndex ? "…" : "")
    }

    static func segments(_ value: String, query: String) -> [ChatListSearchSegment] {
        let text = normalizedText(value)
        var result: [ChatListSearchSegment] = []
        var cursor = text.startIndex
        for match in ranges(in: text, query: query) {
            if cursor < match.lowerBound {
                result.append(.init(text: String(text[cursor..<match.lowerBound]), isMatch: false))
            }
            result.append(.init(text: String(text[match]), isMatch: true))
            cursor = match.upperBound
        }
        if cursor < text.endIndex {
            result.append(.init(text: String(text[cursor...]), isMatch: false))
        }
        return result
    }

    private static func normalizedText(_ text: String) -> String {
        String(text.prefix(8_192)).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func ranges(in text: String, query: String) -> [Range<String.Index>] {
        let terms = query.split(whereSeparator: \.isWhitespace).prefix(8).map { String($0.prefix(128)) }
        var found: [Range<String.Index>] = []
        for term in terms where !term.isEmpty {
            var cursor = text.startIndex
            while cursor < text.endIndex,
                  let range = text.range(of: term, options: [.caseInsensitive, .diacriticInsensitive], range: cursor..<text.endIndex) {
                found.append(range)
                cursor = range.upperBound
            }
        }
        var merged: [Range<String.Index>] = []
        for range in found.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let previous = merged.last, range.lowerBound <= previous.upperBound {
                merged[merged.count - 1] = previous.lowerBound..<max(previous.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        return merged
    }
}

struct ChatListHighlightedText: View {
    let text: String
    let query: String

    var body: some View {
        Text(annotatedText)
    }

    private var annotatedText: AttributedString {
        var result = AttributedString()
        for segment in ChatListSearchPresentation.segments(text, query: query) {
            var value = AttributedString(segment.text)
            if segment.isMatch {
                value.foregroundColor = NexusColor.electricBlue
                value.inlinePresentationIntent = .stronglyEmphasized
            }
            result.append(value)
        }
        return result
    }
}

struct ChatListHoldPreview: View {
    @Environment(\.locale) private var locale
    let chat: ChatSummary
    let draft: String?
    let messages: [ChatListPreviewMessage]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(ChatListPresentation.displayTitle(for: chat, locale: locale))
                .font(.headline)
                .lineLimit(2)
            if messages.isEmpty {
                Text(copy("Последнее сообщение", "Last message"))
                    .font(.caption).foregroundStyle(.secondary)
                Text(chat.subtitle ?? ChatListPresentation.kindName(chat.kind, locale: locale))
                    .font(.body).lineLimit(4)
            } else {
                ForEach(Array(messages.suffix(4).enumerated()), id: \.offset) { _, message in
                    Text(message.text)
                        .font(.subheadline)
                        .lineLimit(3)
                        .padding(10)
                        .background(message.isOutgoing ? NexusColor.electricBlue.opacity(0.10) : Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                        .frame(maxWidth: .infinity, alignment: message.isOutgoing ? .trailing : .leading)
                }
            }
            if let draft {
                Label(copy("Черновик", "Draft"), systemImage: "pencil")
                    .font(.caption.weight(.semibold)).foregroundStyle(NexusColor.electricBlue)
                Text(draft).font(.subheadline).lineLimit(3)
            }
            Text(copy("Предпросмотр без отметки о прочтении", "Preview without marking as read"))
                .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(idealWidth: 320, maxWidth: 360, alignment: .leading)
        .background(NexusFormBackground())
        .accessibilityElement(children: .combine)
    }

    private func copy(_ russian: String, _ english: String) -> String {
        locale.language.languageCode?.identifier == "en" ? english : russian
    }
}
