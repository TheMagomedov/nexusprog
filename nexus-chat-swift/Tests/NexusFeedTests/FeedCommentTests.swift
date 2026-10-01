import Foundation
import Testing
@testable import NexusFeed

@Suite("Feed comment attachments and durable drafts")
struct FeedCommentTests {
    @Test("Existing text-only comment JSON stays compatible")
    func legacyCommentDecode() throws {
        let comment = FeedComment(id: "existing-id", postID: "post-0", author: FeedAuthor(id: "a", name: "Автор"), body: "Старый ответ")
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(comment)) as? [String: Any])
        json.removeValue(forKey: "media"); json.removeValue(forKey: "sticker")
        let decoded = try JSONDecoder().decode(FeedComment.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(decoded == comment && decoded.media.isEmpty && decoded.sticker == nil)
    }

    @Test("Photo-only comments persist, retry exactly once, retain files and become accepted answers")
    func photoCommentIdentityAndRecovery() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = fixture.repository()
        let post = try await repository.publish(FeedDraft(kind: .question, title: "Как сделать?"))
        let media = try await repository.importPhoto(data: fixture.jpeg, width: 12, height: 8)
        let file = try await repository.mediaURL(media)
        let draft = FeedCommentDraft(postID: post.id, media: [media])
        try await repository.saveCommentDraft(draft)
        let reopened = fixture.repository()
        #expect(try await reopened.loadCommentDraft(postID: post.id) == draft)
        _ = try await reopened.perform(.submitComment(draft))
        _ = try await reopened.perform(.submitComment(draft))
        _ = try await reopened.perform(.acceptAnswer(postID: post.id, commentID: draft.id))
        let restored = fixture.repository()
        let comments = try await restored.post(id: post.id).comments
        #expect(comments.count == 1 && comments.first?.id == draft.id)
        #expect(comments.first?.media == [media] && comments.first?.body == "")
        #expect(try await restored.post(id: post.id).acceptedAnswerID == draft.id)
        #expect(try await restored.loadCommentDraft(postID: post.id).isEmpty)
        #expect(FileManager.default.fileExists(atPath: file.path))
        try await restored.discardUnreferencedMedia(media)
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    @Test("Sticker identities and Unicode emoji captions survive restart without network references")
    func stickerAndEmojiPersistence() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = fixture.repository()
        let text = "Спасибо 👨‍👩‍👧‍👦 👍🏽 ❤️"
        let draft = FeedCommentDraft(postID: "post-0", body: text, sticker: .thanks)
        try await repository.saveCommentDraft(draft)
        #expect(try await fixture.repository().loadCommentDraft(postID: "post-0") == draft)
        _ = try await repository.perform(.submitComment(draft))
        let sent = try #require(try await fixture.repository().post(id: "post-0").comments.first)
        #expect(sent.body == text && sent.sticker == .thanks && sent.media.isEmpty)
        #expect(FeedCommentSticker.allCases.count == Set(FeedCommentSticker.allCases.map(\.id)).count)
    }

    @Test("Drafts are separate for each post and account; replacing photos preserves the caption and frees only unused files")
    func draftIsolationAndAttachmentRemoval() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = fixture.repository()
        let media = try await repository.importPhoto(data: fixture.jpeg, width: 1, height: 1)
        let file = try await repository.mediaURL(media)
        var first = FeedCommentDraft(postID: "post-0", body: "Подпись 😊", media: [media])
        let second = FeedCommentDraft(postID: "post-1", body: "Другая заметка", sticker: .hello)
        try await repository.saveCommentDraft(first)
        try await repository.saveCommentDraft(second)
        first.media = []; first.sticker = .love
        try await repository.saveCommentDraft(first)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(try await fixture.repository().loadCommentDraft(postID: "post-0") == first)
        #expect(try await fixture.repository().loadCommentDraft(postID: "post-1") == second)
        let foreign = fixture.repository(context: FeedContext(accountID: "other-account", userID: "other", displayName: "Другой"))
        #expect(try await foreign.loadCommentDraft(postID: "post-0").isEmpty)
        let invalid = FeedCommentDraft(postID: "post-0", media: [media])
        await #expect(throws: FeedError.permissionDenied) { try await foreign.saveCommentDraft(invalid) }
    }

    @Test("Repository rejects empty, mixed, duplicate, foreign and excessive attachments before changing comments")
    func attachmentValidation() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = fixture.repository()
        var media: [FeedMedia] = []
        for _ in 0..<5 { media.append(try await repository.importPhoto(data: fixture.jpeg, width: 1, height: 1)) }
        let candidates = [
            FeedCommentDraft(postID: "post-0"),
            FeedCommentDraft(postID: "post-0", media: [media[0]], sticker: .hello),
            FeedCommentDraft(postID: "post-0", media: [media[0], media[0]]),
            FeedCommentDraft(postID: "post-0", media: media),
            FeedCommentDraft(postID: "post-0", body: String(repeating: "x", count: 2_001)),
        ]
        for draft in candidates {
            await #expect(throws: FeedError.self) { _ = try await repository.perform(.submitComment(draft)) }
        }
        #expect(try await repository.post(id: "post-0").comments.isEmpty)
        let allowed = FeedCommentDraft(postID: "post-0", body: String(repeating: "👍🏽", count: 2_000), media: Array(media.prefix(4)))
        _ = try await repository.perform(.submitComment(allowed))
        #expect(try await repository.post(id: "post-0").comments.first?.media.count == 4)
        #expect(try await repository.post(id: "post-0").comments.first?.body.count == 2_000)
    }

    @Test("Late autosave cannot resurrect a sent draft and a reused ID cannot change post or payload")
    func lateAutosaveAndIdempotencyConflict() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = fixture.repository()
        var draft = FeedCommentDraft(postID: "post-0", body: "Один комментарий")
        try await repository.saveCommentDraft(draft)
        _ = try await repository.perform(.submitComment(draft))
        try await repository.saveCommentDraft(draft)
        #expect(try await fixture.repository().loadCommentDraft(postID: "post-0").isEmpty)
        draft.body = "Изменённое содержимое под тем же ID"
        await #expect(throws: FeedError.self) { _ = try await repository.perform(.submitComment(draft)) }
        let foreignPost = FeedCommentDraft(id: draft.id, postID: "post-1", body: "Один комментарий")
        await #expect(throws: FeedError.self) { _ = try await repository.perform(.submitComment(foreignPost)) }
        #expect(try await repository.post(id: "post-0").comments.count == 1)
        #expect(try await repository.post(id: "post-1").comments.isEmpty)
    }

    @Test("A failed manifest write keeps the previous comment draft and its photo")
    func failedDraftWritePreservesFiles() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = fixture.repository()
        let media = try await repository.importPhoto(data: fixture.jpeg, width: 1, height: 1)
        let file = try await repository.mediaURL(media)
        let draft = FeedCommentDraft(postID: "post-0", body: "Не потерять", media: [media])
        try await repository.saveCommentDraft(draft)
        let manifest = try fixture.documentURL()
        let original = try Data(contentsOf: manifest)
        try FileManager.default.removeItem(at: manifest)
        try FileManager.default.createDirectory(at: manifest, withIntermediateDirectories: false)
        var changed = draft; changed.media = []; changed.sticker = .wow
        await #expect(throws: FeedError.storage) { try await repository.saveCommentDraft(changed) }
        #expect(try await repository.loadCommentDraft(postID: "post-0") == draft)
        #expect(FileManager.default.fileExists(atPath: file.path))
        #expect(try await repository.post(id: "post-0").comments.isEmpty)
        try FileManager.default.removeItem(at: manifest)
        try original.write(to: manifest, options: .atomic)
        #expect(try await fixture.repository().loadCommentDraft(postID: "post-0") == draft)
    }

    @Test("Permanent author deletion clears comment media and drafts while preserving shared references")
    func deletionReclaimsCommentFiles() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = fixture.repository()
        let post = try await repository.publish(FeedDraft(body: "Своя публикация"))
        let media = try await repository.importPhoto(data: fixture.jpeg, width: 1, height: 1)
        let file = try await repository.mediaURL(media)
        let comment = FeedCommentDraft(postID: post.id, media: [media])
        _ = try await repository.perform(.submitComment(comment))
        let otherDraft = FeedCommentDraft(postID: "post-1", body: "Общая фотография", media: [media])
        try await repository.saveCommentDraft(otherDraft)
        _ = try await repository.perform(.deleteOwnPost(postID: post.id))
        #expect(try await repository.post(id: post.id).comments.first?.media.isEmpty == true)
        #expect(FileManager.default.fileExists(atPath: file.path))
        try await repository.saveCommentDraft(FeedCommentDraft(postID: "post-1"))
        #expect(!FileManager.default.fileExists(atPath: file.path))
        await #expect(throws: FeedError.notFound) {
            try await repository.saveCommentDraft(FeedCommentDraft(postID: post.id, body: "Новый черновик к удалённому посту"))
        }
    }

    @Test("Moderator-hidden comment photos remain available for a successful appeal")
    func moderationKeepsCommentFiles() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let context = FeedContext(accountID: "account", userID: "me", displayName: "Я", roles: [.init(role: .administrator)])
        let repository = fixture.repository(context: context)
        let media = try await repository.importPhoto(data: fixture.jpeg, width: 1, height: 1)
        _ = try await repository.perform(.submitComment(FeedCommentDraft(postID: "post-0", media: [media])))
        let snapshot = try await repository.perform(.report(postID: "post-0", reason: .other, note: "Проверка"))
        let report = try #require(snapshot.reports.first)
        _ = try await repository.perform(.resolveReport(id: report.id, decision: .remove, note: "Проверяем"))
        let reopened = fixture.repository(context: context)
        #expect(try await reopened.post(id: "post-0").comments.first?.media == [media])
        #expect(try await reopened.mediaURL(media).lastPathComponent == media.relativePath)
        _ = try await reopened.perform(.appealReport(id: report.id, note: "Пересмотреть"))
        _ = try await reopened.perform(.resolveReport(id: report.id, decision: .restore, note: "Восстановить"))
        #expect(try await reopened.post(id: "post-0").comments.first?.media == [media])
    }

    @Test("Production-unavailable comment APIs never claim local success")
    func unavailableCommentsFailClosed() async throws {
        let repository = FeedUnavailableRepository(context: FeedTestFixture.context)
        await #expect(throws: FeedError.unavailable) { _ = try await repository.loadCommentDraft(postID: "post-0") }
        await #expect(throws: FeedError.unavailable) { try await repository.saveCommentDraft(FeedCommentDraft(postID: "post-0", sticker: .hello)) }
        await #expect(throws: FeedError.unavailable) { _ = try await repository.perform(.submitComment(FeedCommentDraft(postID: "post-0", sticker: .hello))) }
    }

    @Test("Revoked presentation refuses comment draft reads, writes and submission")
    @MainActor
    func revokedStoreRejectsComments() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let store = NexusFeedStore(repository: fixture.repository())
        await store.refresh()
        let draft = FeedCommentDraft(postID: "post-0", body: "Сохранённый черновик", sticker: .support)
        #expect(await store.saveCommentDraft(draft))
        let barrier = store.beginRevocationBarrier()
        await barrier.value
        #expect(await store.loadCommentDraft(postID: "post-0") == nil)
        #expect(!(await store.submitComment(draft)))
        #expect(!(await store.saveCommentDraft(FeedCommentDraft(postID: "post-0", body: "После выхода"))))
        #expect(try await fixture.repository().loadCommentDraft(postID: "post-0") == draft)
        #expect(try await fixture.repository().post(id: "post-0").comments.isEmpty)
    }
}
