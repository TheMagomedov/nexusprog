import Foundation
import Testing
@testable import NexusFeed

@Suite("Feed comment grouping")
struct FeedCommentGroupingTests {
    private typealias Position = FeedCommentGrouping.Position
    private let noon = Date(timeIntervalSinceReferenceDate: 12 * 60 * 60)

    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        return value
    }

    private func comment(_ id: String, seconds: TimeInterval = 0, authorID: String = "anna", postID: String = "post") -> FeedComment {
        FeedComment(id: id, postID: postID, author: FeedAuthor(id: authorID, name: "Anna"),
                    body: id, createdAt: noon.addingTimeInterval(seconds))
    }

    @Test("Empty and single timelines have safe outer boundaries")
    func outerBoundaries() {
        #expect(FeedCommentGrouping.positions(for: [], calendar: calendar).isEmpty)
        #expect(FeedCommentGrouping.positions(for: [comment("only")], calendar: calendar) == [
            "only": Position(beginsGroup: true, endsGroup: true, startsDay: true)
        ])
    }

    @Test("Equal timestamps and exactly five minutes join; larger gaps split")
    func inclusiveInterval() {
        let comments = [comment("first"), comment("same-time"), comment("five-minutes", seconds: 300),
                        comment("after-gap", seconds: 600.001)]
        #expect(FeedCommentGrouping.positions(for: comments, calendar: calendar) == [
            "first": Position(beginsGroup: true, endsGroup: false, startsDay: true),
            "same-time": Position(beginsGroup: false, endsGroup: false, startsDay: false),
            "five-minutes": Position(beginsGroup: false, endsGroup: true, startsDay: false),
            "after-gap": Position(beginsGroup: true, endsGroup: true, startsDay: false)
        ])
    }

    @Test("Interleaved authors and different posts break consecutive runs")
    func identityBoundaries() {
        let comments = [comment("a1"), comment("a2", seconds: 60),
                        comment("b", seconds: 120, authorID: "another-anna"),
                        comment("a3", seconds: 180), comment("other-post", seconds: 240, postID: "other")]
        let positions = FeedCommentGrouping.positions(for: comments, calendar: calendar)
        #expect(positions["a1"] == Position(beginsGroup: true, endsGroup: false, startsDay: true))
        #expect(positions["a2"] == Position(beginsGroup: false, endsGroup: true, startsDay: false))
        for id in ["b", "a3", "other-post"] {
            #expect(positions[id] == Position(beginsGroup: true, endsGroup: true, startsDay: false))
        }
    }

    @Test("Day boundaries follow the supplied calendar timezone even one second apart")
    func calendarDayBoundary() {
        let before = comment("before", seconds: 9 * 60 * 60 - 1)
        let after = comment("after", seconds: 9 * 60 * 60)
        let utc = FeedCommentGrouping.positions(for: [before, after], calendar: calendar)
        #expect(utc["before"]?.endsGroup == false)
        #expect(utc["after"] == Position(beginsGroup: false, endsGroup: true, startsDay: false))

        var local = calendar
        local.timeZone = TimeZone(secondsFromGMT: 3 * 60 * 60)!
        let midnight = FeedCommentGrouping.positions(for: [before, after], calendar: local)
        #expect(midnight["before"]?.endsGroup == true)
        #expect(midnight["after"] == Position(beginsGroup: true, endsGroup: true, startsDay: true))
    }

    @Test("Reversed timestamps split groups without changing source order or inventing a day")
    func reversedDates() {
        let comments = [comment("later-first", seconds: 180), comment("earlier-second", seconds: 120),
                        comment("third", seconds: 150)]
        let positions = FeedCommentGrouping.positions(for: comments, calendar: calendar)
        #expect(positions == [
            "later-first": Position(beginsGroup: true, endsGroup: true, startsDay: true),
            "earlier-second": Position(beginsGroup: true, endsGroup: false, startsDay: false),
            "third": Position(beginsGroup: false, endsGroup: true, startsDay: false)
        ])
        #expect(comments.map(\.id) == ["later-first", "earlier-second", "third"])
    }

    @Test("Deleted comments are standalone boundaries and do not connect their neighbours")
    func deletedBoundaries() {
        var deleted = comment("deleted", seconds: 60)
        deleted.deletedAt = noon.addingTimeInterval(400)
        var lastDeleted = comment("last-deleted", seconds: 240)
        lastDeleted.deletedAt = noon.addingTimeInterval(500)
        let comments = [comment("first"), deleted, comment("after", seconds: 120),
                        comment("next", seconds: 180), lastDeleted]
        #expect(FeedCommentGrouping.positions(for: comments, calendar: calendar) == [
            "first": Position(beginsGroup: true, endsGroup: true, startsDay: true),
            "deleted": Position(beginsGroup: true, endsGroup: true, startsDay: false),
            "after": Position(beginsGroup: true, endsGroup: false, startsDay: false),
            "next": Position(beginsGroup: false, endsGroup: true, startsDay: false),
            "last-deleted": Position(beginsGroup: true, endsGroup: true, startsDay: false)
        ])
    }

    @Test("Edits and display-name changes do not change creation-time author grouping")
    func stableAuthorAndCreationDate() {
        let first = comment("first")
        let second = FeedComment(id: "second", postID: first.postID,
                                 author: FeedAuthor(id: first.author.id, name: "Updated name"), body: "Edited",
                                 createdAt: noon.addingTimeInterval(60), editedAt: noon.addingTimeInterval(86_400))
        let positions = FeedCommentGrouping.positions(for: [first, second], calendar: calendar)
        #expect(positions["first"]?.endsGroup == false)
        #expect(positions["second"] == Position(beginsGroup: false, endsGroup: true, startsDay: false))
    }
}
