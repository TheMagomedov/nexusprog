import Foundation
import Testing
@testable import NexusFeed

@Suite("Account-local Feed persistence and permissions")
struct LocalFeedRepositoryTests {
    @Test("Likes, follows, collections and filters survive reopening without affecting another account")
    func durableActionsAndIsolation() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = fixture.repository()
        let id = fixture.posts[0].id
        _ = try await repository.perform(.setLike(postID: id, value: true))
        _ = try await repository.perform(.setLike(postID: id, value: true))
        _ = try await repository.perform(.setFollowing(authorID: "author", value: true))
        let snapshot = try await repository.perform(.createCollection(name: "Для работы"))
        let collection = try #require(snapshot.collections.first)
        _ = try await repository.perform(.setCollectionPost(collectionID: collection.id, postID: id, included: true))
        let reopened = fixture.repository()
        let restored = try await reopened.post(id: id)
        #expect(restored.isLiked && restored.likeCount == 1)
        #expect(restored.isSaved && restored.isFollowingAuthor)
        let saved = try await reopened.page(query: FeedQuery(savedOnly: true, collectionID: collection.id), cursor: nil, limit: 20)
        #expect(saved.items.map(\.id) == [id])
        let other = fixture.repository(context: FeedContext(accountID: "other", userID: "other", displayName: "Другой"))
        #expect(try await other.post(id: id).likeCount == 0)
        #expect(try await other.loadSnapshot().collections.isEmpty)
        _ = try await reopened.perform(.setHidden(postID: id, value: true))
        #expect(try await reopened.page(query: FeedQuery(), cursor: nil, limit: 100).items.allSatisfy { $0.id != id })
        _ = try await reopened.perform(.setHidden(postID: id, value: false))
        #expect(try await reopened.page(query: FeedQuery(), cursor: nil, limit: 100).items.contains { $0.id == id })
    }

    @Test("Keyset pages do not duplicate or drift when a new publication arrives")
    func stablePagingAndQueryScope() async throws {
        let fixture = try FeedTestFixture(count: 45); defer { fixture.remove() }
        let repository = fixture.repository()
        let first = try await repository.page(query: FeedQuery(), cursor: nil, limit: 7)
        let cursor = try #require(first.nextCursor)
        _ = try await repository.publish(FeedDraft(body: "Появилось после первой страницы"))
        var ids = first.items.map(\.id)
        var next: FeedCursor? = cursor
        while let value = next {
            let page = try await repository.page(query: FeedQuery(), cursor: value, limit: 7)
            ids += page.items.map(\.id); next = page.nextCursor
        }
        #expect(ids.count == 45 && Set(ids).count == 45)
        #expect(Set(ids) == Set(fixture.posts.map(\.id)))
        await #expect(throws: FeedError.staleCursor) {
            _ = try await repository.page(query: FeedQuery(search: "другое"), cursor: cursor, limit: 7)
        }
        let other = fixture.repository(context: FeedContext(accountID: "other", userID: "other", displayName: "Другой"))
        await #expect(throws: FeedError.staleCursor) {
            _ = try await other.page(query: FeedQuery(), cursor: cursor, limit: 7)
        }
    }

    @Test("Search, subscription, interest and blocked-author views use the same post identities")
    func discoveryFilters() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = fixture.repository()
        #expect(try await repository.page(query: FeedQuery(mode: .subscriptions), cursor: nil, limit: 100).items.isEmpty)
        _ = try await repository.perform(.setFollowing(authorID: "author", value: true))
        #expect(try await repository.page(query: FeedQuery(mode: .subscriptions), cursor: nil, limit: 100).items.count == fixture.posts.count)
        let searched = try await repository.page(query: FeedQuery(search: "заметка 3"), cursor: nil, limit: 100)
        #expect(searched.items.map(\.id) == ["post-3"])
        _ = try await repository.perform(.setInterests([.design]))
        #expect(try await repository.page(query: FeedQuery(), cursor: nil, limit: 1).items.first?.category == .design)
        _ = try await repository.perform(.setNotInterested(postID: "post-3", value: true))
        #expect(try await repository.page(query: FeedQuery(search: "заметка 3"), cursor: nil, limit: 20).items.isEmpty)
        _ = try await repository.perform(.setBlocked(authorID: "author", value: true))
        #expect(try await repository.page(query: FeedQuery(), cursor: nil, limit: 100).items.isEmpty)
        _ = try await repository.perform(.setBlocked(authorID: "author", value: false))
        #expect(try await repository.page(query: FeedQuery(), cursor: nil, limit: 100).items.count == fixture.posts.count - 1)
    }

    @Test("Owned photos and drafts survive reopening; publish is idempotent and keeps shared file references")
    func mediaAndDraftDurability() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = fixture.repository()
        let media = try await repository.importPhoto(data: fixture.jpeg, width: 8, height: 8)
        let file = try await repository.mediaURL(media)
        let draft = FeedDraft(kind: .photoCarousel, body: "Подпись", media: [media])
        try await repository.saveDraft(draft)
        let reopened = fixture.repository()
        #expect(try await reopened.loadSnapshot().draft == draft)
        #expect(try await reopened.mediaURL(media) == file)
        let first = try await reopened.publish(draft)
        let second = try await reopened.publish(draft)
        #expect(first.id == second.id && first.id == draft.id)
        #expect(try await reopened.loadSnapshot().draft.isEmpty)
        try await reopened.discardUnreferencedMedia(media)
        #expect(FileManager.default.fileExists(atPath: file.path), "Published media must not be removed by draft cleanup")
        let page = try await reopened.page(query: FeedQuery(), cursor: nil, limit: 100)
        #expect(page.items.filter { $0.id == draft.id }.count == 1)
    }

    @Test("Removed draft photos and abandoned imports are reclaimed; foreign paths are refused")
    func mediaCleanupAndContainment() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = fixture.repository()
        let media = try await repository.importPhoto(data: fixture.jpeg, width: 8, height: 8)
        let url = try await repository.mediaURL(media)
        var draft = FeedDraft(kind: .photoCarousel, media: [media])
        try await repository.saveDraft(draft)
        draft.media = []
        try await repository.saveDraft(draft)
        #expect(!FileManager.default.fileExists(atPath: url.path))
        let abandoned = try await repository.importPhoto(data: fixture.jpeg, width: 8, height: 8)
        let abandonedURL = try await repository.mediaURL(abandoned)
        _ = try await fixture.repository().loadSnapshot()
        #expect(!FileManager.default.fileExists(atPath: abandonedURL.path))
        let forged = FeedMedia(id: UUID().uuidString, relativePath: "../feed-v1.json", width: 8, height: 8, byteCount: 6)
        await #expect(throws: FeedError.permissionDenied) { _ = try await repository.mediaURL(forged) }
        await #expect(throws: FeedError.permissionDenied) {
            try await repository.saveDraft(FeedDraft(kind: .photoCarousel, media: [forged]))
        }
    }

    @Test("Category and community permissions must both match; curator rights do not imply publisher rights")
    func independentPermissionScopes() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let context = FeedContext(accountID: "account", userID: "me", displayName: "Я", roles: [
            FeedRoleAssignment(role: .curator, communityID: "community", category: .design),
        ])
        let repository = fixture.repository(context: context)
        _ = try await repository.perform(.setCuratorPick(postID: "post-1", value: true))
        await #expect(throws: FeedError.permissionDenied) {
            _ = try await repository.perform(.setCuratorPick(postID: "post-0", value: true))
        }
        let foreign = FeedPost(id: "foreign", author: FeedAuthor(id: "author", name: "Автор"),
                               community: FeedCommunity(id: "different", name: "Другое"), category: .design, body: "Текст")
        let separate = LocalFeedRepository(context: context, directoryURL: fixture.root.appendingPathComponent("different"), seedPosts: [foreign])
        await #expect(throws: FeedError.permissionDenied) {
            _ = try await separate.perform(.setCuratorPick(postID: foreign.id, value: true))
        }
        await #expect(throws: FeedError.permissionDenied) {
            _ = try await repository.publish(FeedDraft(category: .design, body: "Под видом сообщества",
                community: FeedCommunity(id: "community", name: "Сообщество")))
        }
    }

    @Test("Reports require a role-scoped decision, support one appeal and preserve an audit trail")
    func moderationAndAppealAudit() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let regular = fixture.repository()
        let initial = try await regular.perform(.report(postID: "post-1", reason: .spam, note: "Проверьте"))
        let report = try #require(initial.reports.first)
        await #expect(throws: FeedError.permissionDenied) {
            _ = try await regular.perform(.resolveReport(id: report.id, decision: .remove, note: "Обоснование"))
        }
        let moderator = fixture.repository(context: FeedContext(accountID: "account", userID: "me", displayName: "Я", roles: [
            FeedRoleAssignment(role: .moderator, communityID: "community", category: .design),
        ]))
        _ = try await moderator.perform(.resolveReport(id: report.id, decision: .remove, note: "Локальное решение"))
        #expect(try await moderator.post(id: "post-1").isRemoved)
        _ = try await moderator.perform(.appealReport(id: report.id, note: "Прошу пересмотреть"))
        let final = try await moderator.perform(.resolveReport(id: report.id, decision: .restore, note: "Решение пересмотрено"))
        #expect(final.reports.first?.status == .restored)
        #expect(final.audit.map(\.action) == ["report.created", "report.remove", "report.appealed", "report.restore"])
        #expect(!(try await moderator.post(id: "post-1").isRemoved))
        #expect(try await fixture.repository().loadSnapshot().audit == final.audit)
    }

    @Test("A local administrator can grant and revoke scoped roles with persisted audit records")
    func grantAndRevokeRoles() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let admin = fixture.repository(context: FeedContext(accountID: "account", userID: "me", displayName: "Я", roles: [FeedRoleAssignment(role: .administrator)]))
        let snapshot = try await admin.perform(.grantRole(userID: "helper", role: .moderator, communityID: "community", category: .design))
        let grant = try #require(snapshot.roleGrants.first)
        #expect(grant.assignment.category == .design && grant.assignment.communityID == "community")
        let revoked = try await admin.perform(.revokeRole(grantID: grant.id))
        #expect(revoked.roleGrants.isEmpty)
        #expect(revoked.audit.map(\.action) == ["role.granted", "role.revoked"])
        let regular = fixture.repository()
        await #expect(throws: FeedError.permissionDenied) {
            _ = try await regular.perform(.grantRole(userID: "me", role: .administrator, communityID: nil))
        }
    }

    @Test("One canonical question owns its comments and accepted answer")
    func acceptedAnswerIdentity() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = fixture.repository()
        let question = try await repository.publish(FeedDraft(kind: .question, category: .questions, title: "Как это работает?"))
        _ = try await repository.perform(.addComment(postID: question.id, body: "Вот решение"))
        let comment = try #require(try await repository.post(id: question.id).comments.first)
        _ = try await repository.perform(.acceptAnswer(postID: question.id, commentID: comment.id))
        #expect(try await repository.post(id: question.id).acceptedAnswerID == comment.id)
        await #expect(throws: FeedError.notFound) {
            _ = try await repository.perform(.acceptAnswer(postID: question.id, commentID: "different-post-comment"))
        }
        await #expect(throws: FeedError.permissionDenied) {
            _ = try await repository.perform(.acceptAnswer(postID: "post-0", commentID: nil))
        }
    }

    @Test("Corrupt data is preserved, not silently replaced with examples")
    func corruptStorageFailsClosed() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        _ = try await fixture.repository().loadSnapshot()
        let file = try fixture.documentURL()
        let corrupt = Data("this is not feed JSON".utf8)
        try corrupt.write(to: file)
        await #expect(throws: FeedError.corruptStorage) { _ = try await fixture.repository().loadSnapshot() }
        #expect(try Data(contentsOf: file) == corrupt)
    }

    @Test("A failed atomic write never publishes a mutation to memory")
    func failedWritePreservesState() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = fixture.repository()
        _ = try await repository.loadSnapshot()
        let url = try fixture.documentURL()
        try FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        await #expect(throws: FeedError.storage) { _ = try await repository.perform(.setLike(postID: "post-0", value: true)) }
        #expect(try await repository.post(id: "post-0").likeCount == 0)
    }

    @Test("Unavailable transport refuses reads, mutations and local publication")
    func unavailableHasNoFakeSuccess() async throws {
        let repository = FeedUnavailableRepository(context: FeedTestFixture.context)
        await #expect(throws: FeedError.unavailable) { _ = try await repository.publish(FeedDraft(body: "Не отправлять")) }
        await #expect(throws: FeedError.unavailable) { _ = try await repository.page(query: FeedQuery(), cursor: nil, limit: 20) }
        await #expect(throws: FeedError.unavailable) { _ = try await repository.perform(.setLike(postID: "anything", value: true)) }
    }
}

struct FeedTestFixture: Sendable {
    static let context = FeedContext(accountID: "account", userID: "me", displayName: "Я")
    let root: URL
    let posts: [FeedPost]
    let jpeg = Data([0xff, 0xd8, 0xff, 0xe0, 0xff, 0xd9])
    init(count: Int = 8) throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("NexusFeedTests-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let now = Date().addingTimeInterval(-3_600)
        posts = (0..<count).map { i in
            FeedPost(id: "post-\(i)", author: FeedAuthor(id: "author", name: "Автор"),
                     community: FeedCommunity(id: "community", name: "Сообщество"),
                     category: i.isMultiple(of: 2) ? .technology : .design,
                     title: "Заметка \(i)", body: "Полезный текст", tags: ["тема"],
                     createdAt: now.addingTimeInterval(-Double(i)))
        }
    }
    func repository(context: FeedContext = Self.context) -> LocalFeedRepository {
        LocalFeedRepository(context: context, directoryURL: root, seedPosts: posts)
    }
    func remove() { try? FileManager.default.removeItem(at: root) }
    func documentURL() throws -> URL {
        let encoded = Self.context.accountID.utf8.map { String(format: "%02x", $0) }.joined()
        return root.appendingPathComponent("account-" + encoded).appendingPathComponent("feed-v1.json")
    }
}
