import Testing
@testable import NexusMessaging

@Suite("Local message link cards")
struct MessageLinkPresentationTests {
    @Test func standaloneURLDoesNotNeedDuplicateURLText() throws {
        let card = try #require(MessageLinkPresentation.first(in:
            "  https://example.com/notes/Useful%20page?token=private#part\n"))
        #expect(card.isStandalone)
        #expect(card.domain == "example.com")
        #expect(card.path == "notes / Useful page")
        #expect(card.url.query == "token=private")
    }

    @Test func proseAndOtherLinksRemainInTheMessageBody() throws {
        let card = try #require(MessageLinkPresentation.first(in:
            "Читайте https://example.com/guide и https://second.example/article"))
        #expect(!card.isStandalone)
        #expect(card.domain == "example.com")
    }

    @Test func phoneAndNonWebSchemesDoNotBecomeWebsiteCards() {
        #expect(MessageLinkPresentation.first(in: "+1 (415) 555-0199") == nil)
        #expect(MessageLinkPresentation.first(in: "mailto:hi@example.com") == nil)
        #expect(MessageLinkPresentation.first(in: "ftp://example.com/file") == nil)
        #expect(MessageLinkPresentation.first(in: "https://user:secret@example.com/file") == nil)
    }

    @Test func pathIsDecodedOnceAndFormattingControlsAreRemoved() throws {
        let literalPercent = try #require(MessageLinkPresentation.first(in:
            "https://example.com/literal%252Fname"))
        #expect(literalPercent.path == "literal%2Fname")
        let card = try #require(MessageLinkPresentation.first(in:
            "https://example.com/a%E2%80%AEb%0Ac"))
        #expect(card.path == "abc")
    }
}
