import Foundation
import Testing
@testable import NexusFeed

@Suite("Comment forwarding draft content")
struct FeedCommentShareTests {
    private let author = FeedAuthor(id: "commenter", name: "Anna")
    private let post = FeedPost(id: "post", author: FeedAuthor(id: "publisher", name: "Alex"),
                                category: .design, title: "A quieter interface", body: "Original publication")

    @Test("Forwarding preserves the complete comment and both authors without substituting the publication")
    func textAndContext() {
        let body = "  Спасибо 👨‍👩‍👧‍👦\n\n" + String(repeating: "👍🏽", count: 1_970) + "  "
        let comment = FeedComment(postID: post.id, author: author, body: body)
        let text = comment.shareExcerpt(in: post, locale: Locale(identifier: "en_US"))
        #expect(text.hasPrefix("Comment by Anna · Nexus\n\nPost by Alex\nA quieter interface\n\n"))
        #expect(text.hasSuffix(body))
        #expect(!text.contains("Original publication"))
        #expect(!text.contains("not attached"))
    }

    @Test("Photo-only forwarding describes every attachment without exposing private paths")
    func photoDescriptors() {
        let media = (0..<2).map {
            FeedMedia(id: "private-id-\($0)", relativePath: "account-secret/photos/\($0).jpg",
                      width: 640, height: 480, byteCount: 800)
        }
        let comment = FeedComment(postID: post.id, author: author, body: "", media: media)
        let text = comment.shareExcerpt(in: post, locale: Locale(identifier: "en"))
        #expect(text.contains("Photos: 2"))
        #expect(text.contains("original files are not attached"))
        #expect(!text.contains("account-secret"))
        #expect(!text.contains("private-id"))
        #expect(!text.contains("file:"))
    }

    @Test("Sticker descriptions follow the selected locale and keep authored text unchanged")
    func localizedSticker() {
        let comment = FeedComment(postID: post.id, author: author, body: "Спасибо!", sticker: .thanks)
        let english = comment.shareExcerpt(in: post, locale: Locale(identifier: "en"))
        let russian = comment.shareExcerpt(in: post, locale: Locale(identifier: "ru_RU"))
        #expect(english.contains("\n\nСпасибо!\n\nSticker: Thank you!"))
        #expect(russian.contains("Комментарий от Anna"))
        #expect(russian.contains("Стикер: Спасибо!"))
        #expect(russian.contains("исходные файлы не прикреплены"))
    }

    @Test("Untitled posts retain context and voice descriptions include a safe duration")
    func voiceAndUntitledContext() {
        var untitled = post
        untitled.title = "  "
        untitled.body = String(repeating: "Context ", count: 40)
        let media = FeedMedia(id: "voice", relativePath: "private/voice.m4a", width: 0, height: 0, byteCount: 100)
        var comment = FeedComment(postID: post.id, author: author, body: "",
                                  voice: FeedCommentVoice(media: media, duration: 75.9, waveform: []))
        let text = comment.shareExcerpt(in: untitled, locale: Locale(identifier: "en"))
        #expect(text.contains("Post by Alex\n" + String(untitled.body.prefix(180))))
        #expect(text.contains("Voice message: 1:15"))
        #expect(text.contains("original files are not attached"))
        #expect(!text.contains(media.relativePath))
        comment.voice = FeedCommentVoice(media: media, duration: .infinity, waveform: [])
        #expect(comment.shareExcerpt(in: post, locale: Locale(identifier: "en")).contains("Voice message: 0:00"))
    }
}
