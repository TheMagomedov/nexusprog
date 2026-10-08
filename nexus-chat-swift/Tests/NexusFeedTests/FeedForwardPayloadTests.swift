import Foundation
import Testing
@testable import NexusFeed

@Suite("Structured Feed forwarding")
struct FeedForwardPayloadTests {
    private let context = FeedContext(accountID: "private-account@example.com", userID: "me", displayName: "Nexus")
    private let author = FeedAuthor(id: "author", name: "Anna")

    @Test("Source links are account-scoped and round-trip escaped post/comment IDs")
    func scopedSourceLinks() throws {
        let source = FeedForwardPayload.Source(accountID: context.accountID, postID: "post / +?&🎨", commentID: "reply &=#")
        let restored = try #require(FeedForwardPayload.Source(url: source.url))
        #expect(restored == source)
        #expect(restored.belongs(to: context.accountID))
        #expect(!restored.belongs(to: "another-account"))
        #expect(!source.url.absoluteString.contains(context.accountID))
        #expect(source.accountScope.count == 64)
    }

    @Test("Source routing rejects ambiguous, external and malformed links")
    func rejectsUntrustedLinks() throws {
        let source = FeedForwardPayload.Source(accountID: context.accountID, postID: "post")
        let valid = source.url.absoluteString
        for value in [valid + "&post=other", valid + "&comment=", valid + "&extra=value", valid + "#fragment",
                      valid.replacingOccurrences(of: "nexus-feed:", with: "https:"),
                      valid.replacingOccurrences(of: "//source?", with: "//source/path?"),
                      valid.replacingOccurrences(of: "//source?", with: "//user@source?"),
                      valid.replacingOccurrences(of: "//source?", with: "//source:443?"),
                      valid.replacingOccurrences(of: source.accountScope, with: "account"),
                      valid.replacingOccurrences(of: "post=post", with: "post=") ] {
            #expect(FeedForwardPayload.Source(url: try #require(URL(string: value))) == nil)
        }
    }

    @Test("Comment snapshots preserve full text, reply context and original attachment identities")
    func originalCommentSnapshot() throws {
        let post = FeedPost(id: "post", author: author, category: .design, title: "Original post", body: "Post body")
        let photo = FeedMedia(id: "photo", relativePath: "owned/photo.jpg", width: 800, height: 600, byteCount: 100)
        let voice = FeedMedia(id: "voice", relativePath: "owned/voice.m4a", width: 0, height: 0, byteCount: 200)
        let quote = FeedCommentQuote(commentID: "earlier", authorName: "Leo", text: "Question")
        let body = " \n" + String(repeating: "👍🏽 Text\n", count: 200) + "  "
        let comment = FeedComment(id: "comment", postID: post.id, author: author, body: body, media: [photo],
            sticker: .thanks, voice: FeedCommentVoice(media: voice, duration: 4.5, waveform: [0.2, 0.5]), reply: quote)
        let payload = FeedForwardPayload.comment(comment, in: post, context: context, locale: Locale(identifier: "en"))
        #expect(payload.text == body)
        #expect(payload.title == post.title)
        #expect(payload.source.commentID == comment.id)
        #expect(payload.reply == quote)
        #expect(payload.attachments.map(\.media) == [photo, voice])
        #expect(payload.attachments.last?.isVoice == true)
        #expect(payload.attachments.last?.duration == 4.5)
        #expect(payload.sticker == .thanks)
        #expect(!payload.plainText.contains(photo.relativePath))
        #expect(!payload.sourceURL.absoluteString.contains(voice.relativePath))
        #expect(try JSONDecoder().decode(FeedForwardPayload.self, from: JSONEncoder().encode(payload)) == payload)
    }

    @Test("Post payload identity ignores reaction counters but notices edits")
    func stableSnapshotAndPoll() {
        var post = FeedPost(id: "post", author: author, category: .design, title: "Choose", body: "Body")
        post.poll = FeedPoll(question: "Which one?", options: [.init(text: "A"), .init(text: "B")])
        let original = FeedForwardPayload.post(post, context: context, locale: Locale(identifier: "ru"))
        post.isLiked.toggle(); post.likeCount += 1
        post.poll?.options[0].voteCount += 1
        #expect(FeedForwardPayload.post(post, context: context, locale: Locale(identifier: "ru")) == original)
        #expect(original.text.contains("Which one?\n• A\n• B"))
        post.body = "Edited"
        #expect(FeedForwardPayload.post(post, context: context, locale: Locale(identifier: "ru")) != original)
    }
}
