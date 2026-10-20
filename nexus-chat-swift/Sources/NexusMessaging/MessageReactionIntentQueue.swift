import NexusDomain

/// The current API stores one reaction per user/message; DELETE has no emoji
/// parameter. Keep only the latest desired selection, serializing requests.
struct MessageReactionIntentQueue {
    struct Request: Equatable {
        let emoji: String
        let selected: Bool
        let revision: UInt64
    }
    private var confirmed: [MessageReaction]
    private var desiredEmoji: String?
    private var revision: UInt64 = 0
    private var hasPendingIntent = false

    init(confirmed: [MessageReaction]) {
        self.confirmed = confirmed
        desiredEmoji = confirmed.first(where: \.isMine)?.emoji
    }

    var presentation: [MessageReaction] {
        Self.setting(desiredEmoji, in: confirmed)
    }

    mutating func toggle(_ emoji: String) {
        desiredEmoji = desiredEmoji == emoji ? nil : emoji
        revision &+= 1
        hasPendingIntent = true
    }

    mutating func next() -> Request? {
        guard hasPendingIntent else { return nil }
        let current = confirmed.first(where: \.isMine)?.emoji
        guard desiredEmoji != current else {
            hasPendingIntent = false
            return nil
        }
        return Request(emoji: desiredEmoji ?? current ?? "", selected: desiredEmoji != nil, revision: revision)
    }

    mutating func complete(_ request: Request, succeeded: Bool) {
        if succeeded {
            confirmed = Self.setting(request.selected ? request.emoji : nil, in: confirmed)
        }
        if revision == request.revision {
            desiredEmoji = confirmed.first(where: \.isMine)?.emoji
            hasPendingIntent = false
        }
    }

    private static func setting(_ emoji: String?, in values: [MessageReaction]) -> [MessageReaction] {
        var result = values.compactMap { value -> MessageReaction? in
            let count = max(0, value.count - (value.isMine ? 1 : 0))
            return count > 0 ? MessageReaction(emoji: value.emoji, count: count, isMine: false) : nil
        }
        if let emoji {
            if let index = result.firstIndex(where: { $0.emoji == emoji }) {
                result[index].count += 1
                result[index].isMine = true
            } else {
                result.append(MessageReaction(emoji: emoji, count: 1, isMine: true))
            }
        }
        return result.sorted { $0.count == $1.count ? $0.emoji < $1.emoji : $0.count > $1.count }
    }
}
