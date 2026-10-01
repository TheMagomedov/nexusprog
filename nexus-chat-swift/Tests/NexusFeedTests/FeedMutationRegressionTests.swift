import Foundation
import Testing
@testable import NexusFeed

@Suite("Feed durable identity and membership")
struct FeedMutationRegressionTests {
    @Test("Community and author subscriptions persist independently and subscriptions are their union")
    func independentCommunitySubscription() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let extra = FeedPost(id: "other-author-same-community", author: FeedAuthor(id: "other", name: "Другой"),
                             community: FeedCommunity(id: "community", name: "Сообщество"),
                             category: .life, body: "Другая публикация", createdAt: Date().addingTimeInterval(-60))
        let outside = FeedPost(id: "same-author-other-community", author: FeedAuthor(id: "author", name: "Автор"),
                               community: FeedCommunity(id: "outside", name: "Другое"),
                               category: .life, body: "Ещё публикация", createdAt: Date().addingTimeInterval(-120))
        let repository = LocalFeedRepository(context: FeedTestFixture.context, directoryURL: fixture.root,
                                              seedPosts: fixture.posts + [extra, outside])
        let query = FeedQuery(mode: .subscriptions)
        _ = try await repository.perform(.setFollowingCommunity(communityID: "community", value: true))
        let communityPage = try await repository.page(query: query, cursor: nil, limit: 100)
        #expect(communityPage.items.count == fixture.posts.count + 1)
        #expect(!communityPage.items.contains { $0.id == outside.id })
        #expect(communityPage.items.allSatisfy { $0.isFollowingCommunity && !$0.isFollowingAuthor })
        _ = try await repository.perform(.setFollowing(authorID: "author", value: true))
        let union = try await repository.page(query: query, cursor: nil, limit: 100)
        #expect(union.items.count == fixture.posts.count + 2)
        #expect(Set(union.items.map(\.id)).count == union.items.count)
        let reopened = fixture.repository()
        #expect(try await reopened.loadSnapshot().preferences.followedCommunityIDs == ["community"])
        _ = try await reopened.perform(.setFollowingCommunity(communityID: "community", value: false))
        #expect(try await reopened.loadSnapshot().preferences.followedAuthorIDs == ["author"])
        #expect(try await reopened.page(query: query, cursor: nil, limit: 100).items.map(\.id).contains(extra.id) == false)
        _ = try await reopened.perform(.setFollowingCommunity(communityID: "community", value: true))
        _ = try await reopened.perform(.setFollowing(authorID: "author", value: false))
        #expect(try await reopened.loadSnapshot().preferences.followedCommunityIDs == ["community"])
        #expect(try await reopened.post(id: extra.id).isFollowingCommunity)
    }

    @Test("Older local manifests decode without the new subscription and edit fields")
    func backwardsCompatibleFields() throws {
        let post = FeedPost(author: FeedAuthor(id: "a", name: "Автор"), category: .life, body: "Текст")
        var encoded = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(post)) as? [String: Any])
        encoded.removeValue(forKey: "isFollowingCommunity")
        encoded.removeValue(forKey: "editedAt")
        encoded.removeValue(forKey: "deletedAt")
        let decoded = try JSONDecoder().decode(FeedPost.self, from: JSONSerialization.data(withJSONObject: encoded))
        #expect(decoded == post)
        let preferences = try JSONDecoder().decode(FeedPreferences.self, from: Data("{\"followedAuthorIDs\":[\"author\"]}".utf8))
        #expect(preferences.followedCommunityIDs.isEmpty && preferences.followedAuthorIDs == ["author"])
    }

    @Test("Own text correction retains canonical comments, answer, reactions and collection identity")
    func ownEditKeepsIdentity() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = fixture.repository()
        let question = try await repository.publish(FeedDraft(kind: .question, category: .questions,
                                                              title: "Вопрос?", body: "До исправления"))
        _ = try await repository.perform(.addComment(postID: question.id, body: "Ответ"))
        let comment = try #require(try await repository.post(id: question.id).comments.first)
        _ = try await repository.perform(.acceptAnswer(postID: question.id, commentID: comment.id))
        _ = try await repository.perform(.setLike(postID: question.id, value: true))
        let snapshot = try await repository.perform(.createCollection(name: "Вопросы"))
        let collection = try #require(snapshot.collections.first)
        _ = try await repository.perform(.setCollectionPost(collectionID: collection.id, postID: question.id, included: true))
        _ = try await repository.perform(.updatePost(postID: question.id, title: "Уточнённый вопрос?", body: "После исправления", tags: ["ответы"]))
        let edited = try await fixture.repository().post(id: question.id)
        #expect(edited.id == question.id && edited.createdAt == question.createdAt)
        #expect(edited.kind == .question && edited.category == .questions && edited.community == question.community)
        #expect(edited.comments == [comment] && edited.acceptedAnswerID == comment.id)
        #expect(edited.isLiked && edited.likeCount == 1 && edited.isSaved && edited.editedAt != nil)
        #expect(edited.title == "Уточнённый вопрос?" && edited.body == "После исправления")
        #expect(try await repository.loadSnapshot().collections.first?.postIDs == [question.id])
        await #expect(throws: FeedError.permissionDenied) {
            _ = try await repository.perform(.updatePost(postID: "post-0", title: "Чужое", body: "Текст", tags: []))
        }
        await #expect(throws: FeedError.permissionDenied) {
            _ = try await repository.perform(.deleteOwnPost(postID: "post-0"))
        }
        _ = try await repository.perform(.deleteOwnPost(postID: question.id))
        _ = try await repository.perform(.deleteOwnPost(postID: question.id))
        let removed = try await fixture.repository().post(id: question.id)
        #expect(removed.isRemoved && removed.deletedAt != nil && removed.comments == [comment])
        #expect(!(try await repository.page(query: FeedQuery(), cursor: nil, limit: 100).items.contains { $0.id == question.id }))
        #expect(try await repository.loadSnapshot().audit.filter { $0.action == "post.deleted" }.count == 1)
        await #expect(throws: FeedError.notFound) {
            _ = try await repository.perform(.updatePost(postID: question.id, title: "Нельзя", body: "Вернуть", tags: []))
        }
    }

    @Test("Text correction preserves imported photo ownership and ordering")
    func ownPhotoEditKeepsMedia() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = fixture.repository()
        let first = try await repository.importPhoto(data: fixture.jpeg, width: 1, height: 1)
        let second = try await repository.importPhoto(data: fixture.jpeg, width: 2, height: 2)
        let post = try await repository.publish(FeedDraft(kind: .photoCarousel, body: "Подпись", media: [first, second]))
        _ = try await repository.perform(.updatePost(postID: post.id, title: "", body: "Исправленная подпись", tags: []))
        #expect(try await repository.post(id: post.id).media == [first, second])
        #expect(try await repository.mediaURL(first).lastPathComponent == first.relativePath)
    }

    @Test("Permanent author deletion frees media quota only after the final post or draft reference")
    func authorDeletionReleasesMediaReferences() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = fixture.repository()
        let photo = try await repository.importPhoto(data: fixture.jpeg, width: 1, height: 1)
        let file = try await repository.mediaURL(photo)
        let first = try await repository.publish(FeedDraft(kind: .photoCarousel, media: [photo]))
        let second = try await repository.publish(FeedDraft(kind: .photoCarousel, media: [photo]))
        let draft = FeedDraft(kind: .photoCarousel, media: [photo])
        try await repository.saveDraft(draft)
        _ = try await repository.perform(.deleteOwnPost(postID: first.id))
        #expect(try await repository.post(id: first.id).media.isEmpty)
        #expect(FileManager.default.fileExists(atPath: file.path))
        _ = try await repository.perform(.deleteOwnPost(postID: second.id))
        #expect(FileManager.default.fileExists(atPath: file.path))
        try await repository.saveDraft(FeedDraft())
        #expect(!FileManager.default.fileExists(atPath: file.path))
        await #expect(throws: FeedError.permissionDenied) { _ = try await repository.mediaURL(photo) }
        let document = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: fixture.documentURL())) as? [String: Any])
        #expect((document["media"] as? [[String: Any]])?.isEmpty == true)
        let reopened = fixture.repository()
        #expect(try await reopened.post(id: first.id).deletedAt != nil)
        #expect(try await reopened.post(id: second.id).media.isEmpty)
    }

    @Test("A moderator removal retains photos so an appeal can restore the same publication")
    func moderatorRemovalRetainsMedia() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let context = FeedContext(accountID: "account", userID: "me", displayName: "Я", roles: [.init(role: .administrator)])
        let repository = fixture.repository(context: context)
        let photo = try await repository.importPhoto(data: fixture.jpeg, width: 1, height: 1)
        let post = try await repository.publish(FeedDraft(kind: .photoCarousel, media: [photo]))
        let reportSnapshot = try await repository.perform(.report(postID: post.id, reason: .other, note: "Проверка"))
        let report = try #require(reportSnapshot.reports.first)
        _ = try await repository.perform(.resolveReport(id: report.id, decision: .remove, note: "Решение"))
        let reopened = fixture.repository(context: context)
        #expect(try await reopened.post(id: post.id).media == [photo])
        #expect(try await reopened.post(id: post.id).deletedAt == nil)
        #expect(try await reopened.mediaURL(photo).lastPathComponent == photo.relativePath)
        _ = try await reopened.perform(.appealReport(id: report.id, note: "Прошу пересмотреть"))
        _ = try await reopened.perform(.resolveReport(id: report.id, decision: .restore, note: "Восстановлено"))
        #expect(try await reopened.post(id: post.id).isRemoved == false)
    }

    @Test("Older author tombstones release their retained photos during cold-load recovery")
    func oldAuthorTombstoneRecovery() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = fixture.repository()
        let photo = try await repository.importPhoto(data: fixture.jpeg, width: 1, height: 1)
        let file = try await repository.mediaURL(photo)
        let post = try await repository.publish(FeedDraft(kind: .photoCarousel, media: [photo]))
        var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: fixture.documentURL())) as? [String: Any])
        var posts = try #require(json["posts"] as? [[String: Any]])
        let index = try #require(posts.firstIndex { $0["id"] as? String == post.id })
        posts[index]["deletedAt"] = Date().timeIntervalSinceReferenceDate
        posts[index]["isRemoved"] = true
        json["posts"] = posts
        try JSONSerialization.data(withJSONObject: json).write(to: fixture.documentURL(), options: .atomic)
        let reopened = fixture.repository()
        #expect(try await reopened.post(id: post.id).media.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test("The writer refuses a manifest larger than the reader can reopen")
    func manifestLimitIsSymmetric() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        // A large seed is deliberately used to exercise the persisted-byte
        // boundary directly without thousands of unrelated user mutations.
        let oversized = FeedPost(author: FeedAuthor(id: "a", name: "Автор"), category: .life,
                                 body: String(repeating: "x", count: LocalFeedRepository.maximumManifestBytes))
        let repository = LocalFeedRepository(context: FeedTestFixture.context, directoryURL: fixture.root, seedPosts: [oversized])
        await #expect(throws: FeedError.self) { _ = try await repository.loadSnapshot() }
        #expect(!FileManager.default.fileExists(atPath: try fixture.documentURL().path))
    }
}
