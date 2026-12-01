import Foundation

public enum FeedReactionKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case heart, thumbsUp, fire, laugh, wow
    public var id: String { rawValue }
    public var emoji: String {
        switch self {
        case .heart: "❤️"
        case .thumbsUp: "👍"
        case .fire: "🔥"
        case .laugh: "😂"
        case .wow: "😮"
        }
    }
}

public struct FeedReaction: Codable, Equatable, Sendable, Identifiable {
    public let kind: FeedReactionKind
    public var count: Int
    public var isSelected: Bool
    public var id: FeedReactionKind { kind }
    public init(kind: FeedReactionKind, count: Int = 0, isSelected: Bool = false) {
        self.kind = kind; self.count = Swift.max(0, count); self.isSelected = isSelected
    }
}

extension Array where Element == FeedReaction {
    mutating func select(_ kind: FeedReactionKind?) {
        for index in indices where self[index].isSelected && self[index].kind != kind {
            self[index].count = Swift.max(0, self[index].count - 1)
            self[index].isSelected = false
        }
        if let kind {
            if let index = firstIndex(where: { $0.kind == kind }) {
                if !self[index].isSelected { self[index].count += 1; self[index].isSelected = true }
            } else { append(FeedReaction(kind: kind, count: 1, isSelected: true)) }
        }
        removeAll { $0.count == 0 && !$0.isSelected }
    }
}

public enum FeedMediaKind: String, Codable, Sendable { case photo, video, audio, sticker }

public struct FeedPollOption: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public var text: String
    public var voteCount: Int
    public init(id: String = UUID().uuidString, text: String, voteCount: Int = 0) {
        self.id = id; self.text = text; self.voteCount = voteCount
    }
}

public struct FeedPoll: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public var question: String
    public var options: [FeedPollOption]
    public var selectedOptionID: String?
    public var totalVotes: Int { options.reduce(0) { $0 + $1.voteCount } }
    public init(id: String = UUID().uuidString, question: String = "", options: [FeedPollOption] = [], selectedOptionID: String? = nil) {
        self.id = id; self.question = question; self.options = options; self.selectedOptionID = selectedOptionID
    }
}

/// A small immutable quote retains context when the source is later edited.
/// Its identity points to a comment in the same post; no media paths are copied.
public struct FeedCommentQuote: Codable, Equatable, Sendable {
    public let commentID: String
    public let authorName: String
    public let text: String
    public init(commentID: String, authorName: String, text: String) {
        self.commentID = commentID; self.authorName = authorName; self.text = text
    }
}
