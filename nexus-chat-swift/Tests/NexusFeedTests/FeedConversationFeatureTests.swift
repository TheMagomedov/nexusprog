import Foundation
import Testing
@testable import NexusFeed

@Suite("Feed conversation and local feature persistence")
struct FeedConversationFeatureTests {
    @Test("Legacy manifests decode new models without losing the existing heart selection")
    func backwardCompatibleDefaults() throws {
        let fixture = try FeedTestFixture(count: 1); defer { fixture.remove() }
        var post = fixture.posts[0]
        post.likeCount = 4; post.isLiked = true
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(post)) as? [String: Any])
        json.removeValue(forKey: "reactions"); json.removeValue(forKey: "poll")
        let decoded = try JSONDecoder().decode(FeedPost.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(decoded.reactions == [FeedReaction(kind: .heart, count: 4, isSelected: true)])
        let comment = FeedComment(postID: post.id, author: post.author, body: "Old comment")
        var commentJSON = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(comment)) as? [String: Any])
        for key in ["reply", "reactions", "editedAt", "deletedAt"] { commentJSON.removeValue(forKey: key) }
        #expect(try JSONDecoder().decode(FeedComment.self, from: JSONSerialization.data(withJSONObject: commentJSON)) == comment)
        let media = FeedMedia(id: "id", relativePath: "id.jpg", width: 10, height: 10, byteCount: 12)
        var mediaJSON = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(media)) as? [String: Any])
        for key in ["kind", "durationSeconds", "mimeType", "waveform"] { mediaJSON.removeValue(forKey: key) }
        #expect(try JSONDecoder().decode(FeedMedia.self, from: JSONSerialization.data(withJSONObject: mediaJSON)) == media)
        var preferences = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(FeedPreferences())) as? [String: Any])
        for key in ["recentSearches", "modeScrollAnchors", "commentScrollAnchors"] { preferences.removeValue(forKey: key) }
        let oldPreferences = try JSONDecoder().decode(FeedPreferences.self, from: JSONSerialization.data(withJSONObject: preferences))
        #expect(oldPreferences.recentSearches.isEmpty && oldPreferences.modeScrollAnchors.isEmpty && oldPreferences.commentScrollAnchors.isEmpty)
    }

    @Test("Reply quotes survive source edit and deletion; draft and comment identities remain stable")
    func repliesAndTombstones() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = fixture.repository()
        let source = FeedCommentDraft(postID: "post-0", body: "Original source")
        _ = try await repository.perform(.submitComment(source))
        let reply = FeedCommentDraft(postID: "post-0", body: "Reply", replyToCommentID: source.id)
        try await repository.saveCommentDraft(reply)
        #expect(try await fixture.repository().loadCommentDraft(postID: "post-0") == reply)
        _ = try await repository.perform(.submitComment(reply))
        _ = try await repository.perform(.submitComment(reply))
        _ = try await repository.perform(.editComment(postID: "post-0", commentID: source.id, body: "Updated source"))
        let edited = try await repository.post(id: "post-0")
        #expect(edited.comments[0].editedAt != nil)
        #expect(edited.comments[1].reply == FeedCommentQuote(commentID: source.id, authorName: "Я", text: "Original source"))
        let pending = FeedCommentDraft(postID: "post-0", body: "Unsent text", replyToCommentID: source.id)
        try await repository.saveCommentDraft(pending)
        _ = try await repository.perform(.deleteOwnComment(postID: "post-0", commentID: source.id))
        let reopened = fixture.repository()
        let post = try await reopened.post(id: "post-0")
        #expect(post.comments.count == 2 && post.commentCount == 1)
        #expect(post.comments[0].id == source.id && post.comments[0].isDeleted && post.comments[0].body.isEmpty)
        #expect(post.comments[1].reply?.text == "Original source")
        #expect(try await reopened.loadCommentDraft(postID: "post-0") == pending)
        await #expect(throws: FeedError.notFound) { _ = try await reopened.perform(.submitComment(pending)) }
        await #expect(throws: FeedError.notFound) { _ = try await reopened.perform(.editComment(postID: "post-0", commentID: source.id, body: "Cannot restore")) }
        await #expect(throws: FeedError.notFound) { _ = try await reopened.perform(.setCommentReaction(postID: "post-0", commentID: source.id, reaction: .heart)) }
        let wrongPost = FeedCommentDraft(postID: "post-1", body: "Cross post reply", replyToCommentID: reply.id)
        await #expect(throws: FeedError.notFound) { _ = try await reopened.perform(.submitComment(wrongPost)) }
        let emptyReply = FeedCommentDraft(postID: "post-0", replyToCommentID: reply.id)
        try await reopened.saveCommentDraft(emptyReply)
        await #expect(throws: FeedError.self) { _ = try await reopened.perform(.submitComment(emptyReply)) }
    }

    @Test("Comment permissions stay author-only and deletion releases only unreferenced files")
    func commentPermissionsAndFiles() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        var seeded = fixture.posts[0]
        seeded.comments = [FeedComment(id: "foreign-comment", postID: seeded.id, author: seeded.author, body: "Other author")]
        let repository = LocalFeedRepository(context: FeedTestFixture.context, directoryURL: fixture.root, seedPosts: [seeded])
        for action in [FeedAction.editComment(postID: seeded.id, commentID: "foreign-comment", body: "Replace"),
                       .deleteOwnComment(postID: seeded.id, commentID: "foreign-comment")] {
            await #expect(throws: FeedError.permissionDenied) { _ = try await repository.perform(action) }
        }
        let media = try await repository.importPhoto(data: fixture.jpeg, width: 1, height: 1)
        let url = try await repository.mediaURL(media)
        let comment = FeedCommentDraft(postID: seeded.id, media: [media])
        _ = try await repository.perform(.submitComment(comment))
        let draft = FeedCommentDraft(postID: seeded.id, body: "Keep attachment", media: [media])
        try await repository.saveCommentDraft(draft)
        _ = try await repository.perform(.deleteOwnComment(postID: seeded.id, commentID: comment.id))
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(try await repository.loadCommentDraft(postID: seeded.id) == draft)
        try await repository.saveCommentDraft(FeedCommentDraft(postID: seeded.id))
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(try await repository.post(id: seeded.id).comments[0].body == "Other author")
    }

    @Test("Changing one local reaction preserves aggregate counts and legacy likes across restart")
    func reactionSelection() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        var seeded = fixture.posts[0]
        seeded.reactions = [FeedReaction(kind: .heart, count: 8), FeedReaction(kind: .fire, count: 2)]
        seeded.likeCount = 8
        let repository = LocalFeedRepository(context: FeedTestFixture.context, directoryURL: fixture.root, seedPosts: [seeded])
        _ = try await repository.perform(.setLike(postID: seeded.id, value: true))
        _ = try await repository.perform(.setReaction(postID: seeded.id, reaction: .fire))
        _ = try await repository.perform(.setReaction(postID: seeded.id, reaction: .fire))
        var post = try await repository.post(id: seeded.id)
        #expect(post.selectedReaction == .fire && !post.isLiked && post.likeCount == 8)
        #expect(post.reactions.first(where: { $0.kind == .fire })?.count == 3)
        let comment = FeedCommentDraft(postID: seeded.id, body: "React here")
        _ = try await repository.perform(.submitComment(comment))
        _ = try await repository.perform(.setCommentReaction(postID: seeded.id, commentID: comment.id, reaction: .laugh))
        _ = try await repository.perform(.setCommentReaction(postID: seeded.id, commentID: comment.id, reaction: .wow))
        let reopened = fixture.repository()
        #expect(try await reopened.post(id: seeded.id).comments[0].reactions == [FeedReaction(kind: .wow, count: 1, isSelected: true)])
        _ = try await reopened.perform(.setReaction(postID: seeded.id, reaction: nil))
        post = try await reopened.post(id: seeded.id)
        #expect(post.selectedReaction == nil && post.likeCount == 8 && post.reactions.first(where: { $0.kind == .fire })?.count == 2)
        _ = try await reopened.perform(.setCommentReaction(postID: seeded.id, commentID: comment.id, reaction: nil))
        #expect(try await reopened.post(id: seeded.id).comments[0].reactions.isEmpty)
    }

    @Test("Poll drafts permit incomplete options, publication validates and votes are reversible/idempotent")
    func polls() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = fixture.repository()
        var draft = FeedDraft(kind: .poll, poll: FeedPoll(question: "Best option?", options: [FeedPollOption(text: "")]))
        try await repository.saveDraft(draft)
        #expect(try await fixture.repository().loadSnapshot().draft == draft)
        draft.kind = .text
        try await repository.saveDraft(draft)
        #expect(try await fixture.repository().loadSnapshot().draft.poll == draft.poll)
        await #expect(throws: FeedError.self) { _ = try await repository.publish(draft) }
        draft.kind = .poll
        await #expect(throws: FeedError.self) { _ = try await repository.publish(draft) }
        draft.poll?.options = [FeedPollOption(text: "One"), FeedPollOption(text: " one ")]
        await #expect(throws: FeedError.self) { _ = try await repository.publish(draft) }
        let options = [FeedPollOption(text: "One"), FeedPollOption(text: "Two")]
        draft.poll?.options = options
        let post = try await repository.publish(draft)
        _ = try await repository.perform(.vote(postID: post.id, optionID: options[0].id))
        _ = try await repository.perform(.vote(postID: post.id, optionID: options[0].id))
        _ = try await repository.perform(.vote(postID: post.id, optionID: options[1].id))
        let reopened = fixture.repository()
        let voted = try #require(try await reopened.post(id: post.id).poll)
        #expect(voted.totalVotes == 1 && voted.options[0].voteCount == 0 && voted.options[1].voteCount == 1)
        #expect(voted.selectedOptionID == options[1].id)
        await #expect(throws: FeedError.notFound) { _ = try await reopened.perform(.vote(postID: post.id, optionID: "foreign-option")) }
        _ = try await reopened.perform(.vote(postID: post.id, optionID: nil))
        #expect(try await reopened.post(id: post.id).poll?.totalVotes == 0)
    }

    @Test("Scoped search, bounded recent history and per-mode/comment anchors survive restart and stay account scoped")
    func searchAndAnchors() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = fixture.repository()
        for value in 0..<25 { _ = try await repository.perform(.rememberSearch("Query \(value)")) }
        _ = try await repository.perform(.rememberSearch(" QUERY 15 "))
        _ = try await repository.perform(.setModeScrollAnchor(mode: .forYou, postID: "post-1"))
        _ = try await repository.perform(.setModeScrollAnchor(mode: .subscriptions, postID: "post-4"))
        let comment = FeedCommentDraft(postID: "post-0", body: "Position")
        _ = try await repository.perform(.submitComment(comment))
        _ = try await repository.perform(.setCommentScrollAnchor(postID: "post-0", commentID: comment.id))
        let reopened = fixture.repository()
        let preferences = try await reopened.loadSnapshot().preferences
        #expect(preferences.recentSearches.count == 20 && preferences.recentSearches.first == "QUERY 15")
        #expect(preferences.recentSearches.filter { $0.lowercased() == "query 15" }.count == 1)
        #expect(preferences.modeScrollAnchors[FeedMode.forYou.rawValue] == "post-1")
        #expect(preferences.modeScrollAnchors[FeedMode.subscriptions.rawValue] == "post-4")
        #expect(preferences.commentScrollAnchors["post-0"] == comment.id)
        #expect(try await reopened.page(query: FeedQuery(authorID: "author", tag: "ТЕМА"), cursor: nil, limit: 100).items.count == 8)
        #expect(try await reopened.page(query: FeedQuery(authorID: "missing"), cursor: nil, limit: 100).items.isEmpty)
        #expect(try await reopened.page(query: FeedQuery(tag: "тем"), cursor: nil, limit: 100).items.isEmpty)
        let foreign = fixture.repository(context: FeedContext(accountID: "another", userID: "someone", displayName: "Someone"))
        #expect(try await foreign.loadSnapshot().preferences.recentSearches.isEmpty)
        _ = try await reopened.perform(.clearRecentSearches)
        #expect(try await reopened.loadSnapshot().preferences.recentSearches.isEmpty)
    }

    @Test("Audio import inspects real bytes; editing media retains draft references and rejects foreign files")
    func mediaOwnershipAndImport() async throws {
        let fixture = try FeedTestFixture(); defer { fixture.remove() }
        let repository = fixture.repository()
        for (kind, mime) in [(FeedMediaKind.video, "video/mp4"), (.audio, "audio/mp4")] {
            await #expect(throws: FeedError.self) { _ = try await repository.importMedia(data: fixture.jpeg, kind: kind, mimeType: mime) }
        }
        let audio = try await repository.importMedia(data: feedTestVoiceData(), kind: .audio, mimeType: "audio/mp4")
        #expect(audio.kind == .audio && (audio.durationSeconds ?? 0) > 0 && audio.mimeType == "audio/mp4")
        #expect(audio.waveform?.count == 64 && audio.waveform?.allSatisfy({ $0.isFinite && (0...1).contains($0) }) == true)
        let file = try await repository.mediaURL(audio)
        let post = try await repository.publish(FeedDraft(kind: .photoCarousel, body: "Audio", media: [audio]))
        try await repository.saveDraft(FeedDraft(kind: .photoCarousel, body: "Protected", media: [audio]))
        _ = try await repository.perform(.updatePost(postID: post.id, title: "", body: "Text now", tags: [], media: []))
        #expect(FileManager.default.fileExists(atPath: file.path))
        #expect(try await repository.post(id: post.id).media.isEmpty)
        let foreign = fixture.repository(context: FeedContext(accountID: "foreign", userID: "foreign", displayName: "Foreign"))
        await #expect(throws: FeedError.permissionDenied) { try await foreign.saveDraft(FeedDraft(kind: .photoCarousel, media: [audio])) }
        try await repository.saveDraft(FeedDraft())
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test("A hidden distant reading anchor cannot force every page to load")
    @MainActor func hiddenReadingAnchorDoesNotScanStream() async throws {
        let fixture = try FeedTestFixture(count: 35); defer { fixture.remove() }
        let repository = fixture.repository()
        _ = try await repository.perform(.setModeScrollAnchor(mode: .forYou, postID: "post-30"))
        _ = try await repository.perform(.setHidden(postID: "post-30", value: true))
        let store = NexusFeedStore(repository: repository, pageSize: 5)
        defer { store.revoke() }
        await store.refresh()
        #expect(store.errorMessage == nil && !store.isLoading)
        #expect(store.posts.count == 5 && store.hasMore)
        #expect(store.scrollAnchorID == nil)
        #expect(!store.posts.contains(where: { $0.id == "post-30" }))
    }

    @Test("Store restores distant mode anchors and exposes bounded author projections without moving the main query")
    @MainActor func storeProjectionAndAnchors() async throws {
        let fixture = try FeedTestFixture(count: 35); defer { fixture.remove() }
        let repository = fixture.repository()
        _ = try await repository.perform(.setModeScrollAnchor(mode: .forYou, postID: "post-30"))
        let store = NexusFeedStore(repository: repository, pageSize: 5)
        // SwiftUI can report the empty list header before the first snapshot loads.
        store.scrollAnchorID = "feed-top"
        await store.refresh()
        #expect(store.scrollAnchorID == "post-30" && store.posts.contains(where: { $0.id == "post-30" }))
        let ids = store.posts.map(\.id)
        let result = await store.loadPosts(query: FeedQuery(authorID: "author"), limit: 12)
        #expect(result.count == 12 && store.posts.map(\.id) == ids && store.scrollAnchorID == "post-30")
        await store.rememberSearch("Found query")
        #expect(store.recentSearches.first == "Found query")
        _ = try await repository.perform(.setFollowing(authorID: "author", value: true))
        _ = try await repository.perform(.setModeScrollAnchor(mode: .subscriptions, postID: "post-15"))
        store.scrollAnchorID = "post-28"
        store.setMode(.subscriptions)
        for _ in 0..<200 { if !store.isLoading { break }; try await Task.sleep(for: .milliseconds(5)) }
        #expect(!store.isLoading && store.scrollAnchorID == "post-15")
        store.scrollAnchorID = "post-10"
        store.setMode(.forYou)
        for _ in 0..<200 { if !store.isLoading { break }; try await Task.sleep(for: .milliseconds(5)) }
        #expect(!store.isLoading && store.scrollAnchorID == "post-28")
        let persisted = try await repository.loadSnapshot().preferences.modeScrollAnchors
        #expect(persisted[FeedMode.forYou.rawValue] == "post-28" && persisted[FeedMode.subscriptions.rawValue] == "post-10")
        store.revoke()
        #expect(await store.loadPosts(query: FeedQuery()).isEmpty)
    }
}
