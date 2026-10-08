import Foundation

/// Groups adjacent comments in their existing presentation order. Comment IDs
/// stay attached to the source rows; this projection never sorts the timeline.
struct FeedCommentGrouping {
    struct Position: Equatable, Sendable {
        let beginsGroup: Bool
        let endsGroup: Bool
        let startsDay: Bool
    }

    static func positions(for comments: [FeedComment], calendar: Calendar = .current) -> [String: Position] {
        var positions: [String: Position] = [:]
        positions.reserveCapacity(comments.count)
        for index in comments.indices {
            let comment = comments[index]
            let previous = index > comments.startIndex ? comments[index - 1] : nil
            let next = index + 1 < comments.endIndex ? comments[index + 1] : nil
            positions[comment.id] = Position(
                beginsGroup: previous.map { !joins($0, comment, calendar: calendar) } ?? true,
                endsGroup: next.map { !joins(comment, $0, calendar: calendar) } ?? true,
                startsDay: previous.map { !calendar.isDate($0.createdAt, inSameDayAs: comment.createdAt) } ?? true
            )
        }
        return positions
    }

    private static func joins(_ previous: FeedComment, _ next: FeedComment, calendar: Calendar) -> Bool {
        guard !previous.isDeleted, !next.isDeleted,
              previous.postID == next.postID, previous.author.id == next.author.id,
              calendar.isDate(previous.createdAt, inSameDayAs: next.createdAt) else { return false }
        let interval = next.createdAt.timeIntervalSince(previous.createdAt)
        // A reversed timestamp is a boundary, not a reason to reorder rows.
        return interval >= 0 && interval <= 5 * 60
    }
}
