import Testing
@testable import NexusMessaging

struct MessageReactionIntentQueueTests {
    @Test func laterRemovalSurvivesSlowAdd() throws {
        var queue = MessageReactionIntentQueue(confirmed: [])
        queue.toggle("❤️")
        let firstValue = queue.next()
        let first = try #require(firstValue)
        queue.toggle("❤️")
        #expect(queue.presentation.isEmpty)
        queue.complete(first, succeeded: true)
        let secondValue = queue.next()
        let second = try #require(secondValue)
        #expect(!second.selected)
        queue.complete(second, succeeded: true)
        let next = queue.next()
        #expect(next == nil)
        #expect(queue.presentation.isEmpty)
    }
    @Test func failedAddDoesNotIssueUnnecessaryRemoval() throws {
        var queue = MessageReactionIntentQueue(confirmed: [])
        queue.toggle("👍")
        let firstValue = queue.next()
        let first = try #require(firstValue)
        queue.toggle("👍")
        queue.complete(first, succeeded: false)
        let next = queue.next()
        #expect(next == nil)
        #expect(queue.presentation.isEmpty)
    }
    @Test func independentIntentsKeepTheirOrderAfterFailure() throws {
        var queue = MessageReactionIntentQueue(confirmed: [])
        queue.toggle("👍")
        let firstValue = queue.next()
        let first = try #require(firstValue)
        queue.toggle("🔥")
        queue.complete(first, succeeded: false)
        #expect(queue.presentation.map(\.emoji) == ["🔥"])
        let next = queue.next()
        #expect(next?.emoji == "🔥")
    }
}
