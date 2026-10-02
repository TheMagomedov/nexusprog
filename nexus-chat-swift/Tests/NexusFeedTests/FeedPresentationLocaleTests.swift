import Foundation
import Testing
@testable import NexusFeed

@Suite("Feed system copy and authored content boundaries")
@MainActor
struct FeedPresentationLocaleTests {
    private let english = Locale(identifier: "en_US")
    private let russian = Locale(identifier: "ru_RU")

    @Test("Real report validation is localized without changing its limit or persisted author text")
    func reportValidationAndContentBoundary() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = fixture.repository()
        let store = NexusFeedStore(repository: repository)
        defer { store.revoke() }
        await store.refresh()

        await store.perform(.report(postID: "post-0", reason: .spam, note: String(repeating: "я", count: 1_001)))
        let lengthError = try #require(store.errorMessage)
        #expect(FeedInterfaceCopy.systemMessage(lengthError, locale: english) == "Text is too long: maximum 1000 characters.")
        #expect(FeedInterfaceCopy.systemMessage(lengthError, locale: russian) == lengthError)
        #expect(try await repository.loadSnapshot().reports.isEmpty)

        // This happens to be a UI translation key, but it belongs to the user.
        let authoredNote = "Сохранить"
        await store.perform(.report(postID: "post-0", reason: .spam, note: authoredNote))
        #expect(store.errorMessage == nil)
        let notice = try #require(store.noticeMessage)
        #expect(FeedInterfaceCopy.systemMessage(notice, locale: english) == "Report saved in the local history.")
        await store.perform(.report(postID: "post-0", reason: .spam, note: "Replacement"))
        let duplicateError = try #require(store.errorMessage)
        #expect(FeedInterfaceCopy.systemMessage(duplicateError, locale: english) == "This report is already awaiting review.")
        let reopened = try await fixture.repository().loadSnapshot()
        #expect(reopened.reports.count == 1 && reopened.reports[0].note == authoredNote)
        #expect(reopened.audit.last?.note.hasSuffix(authoredNote) == true)
    }

    @Test("Rejected voice bytes show the selected language without replacing a durable draft or retaining audio")
    func voiceValidationPreservesDraft() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = fixture.repository()
        let draft = FeedCommentDraft(postID: "post-0", body: "Комментарий", sticker: .hello)
        try await repository.saveCommentDraft(draft)
        let documentBefore = try Data(contentsOf: fixture.documentURL())
        let store = NexusFeedStore(repository: repository)
        defer { store.revoke() }
        let voice = await store.importVoice(data: fixture.jpeg, waveform: [])
        #expect(voice == nil)
        let error = try #require(store.errorMessage)
        #expect(FeedInterfaceCopy.systemMessage(error, locale: english) == "The voice recording could not be read.")
        #expect(FeedInterfaceCopy.systemMessage(error, locale: russian) == "Не удалось прочитать голосовую запись.")
        #expect(try await fixture.repository().loadCommentDraft(postID: "post-0") == draft)
        #expect(try Data(contentsOf: fixture.documentURL()) == documentBefore)
        let files = FileManager.default.enumerator(at: fixture.root, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
        #expect(!files.contains { $0.pathExtension == "m4a" })
    }
}
