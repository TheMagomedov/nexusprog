import CryptoKit
import Foundation
import SwiftUI

/// A Feed snapshot for a user-confirmed local forward. File paths and bytes are
/// resolved by the active store, never accepted from a link or external input.
public struct FeedForwardPayload: Codable, Equatable, Sendable {
    public struct Source: Codable, Equatable, Sendable {
        public let accountScope: String
        public let postID: String
        public let commentID: String?
        /// Only a live Feed projection can provide the revision being reviewed.
        public let expectedRevision: String?

        public init(accountID: String, postID: String, commentID: String? = nil, expectedRevision: String? = nil) {
            accountScope = Self.scope(accountID)
            self.postID = postID
            self.commentID = commentID
            self.expectedRevision = expectedRevision
        }

        public func belongs(to accountID: String) -> Bool { accountScope == Self.scope(accountID) }

        public var url: URL {
            var parts = URLComponents()
            parts.scheme = "nexus-feed"
            parts.host = "source"
            parts.queryItems = [URLQueryItem(name: "scope", value: accountScope), URLQueryItem(name: "post", value: postID)]
            if let commentID { parts.queryItems?.append(URLQueryItem(name: "comment", value: commentID)) }
            return parts.url!
        }

        public init?(url: URL) {
            guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  parts.scheme == "nexus-feed", parts.host == "source", parts.path.isEmpty,
                  parts.user == nil, parts.password == nil, parts.port == nil, parts.fragment == nil,
                  let items = parts.queryItems, (2...3).contains(items.count),
                  Set(items.map(\.name)).count == items.count,
                  items.allSatisfy({ ["scope", "post", "comment"].contains($0.name) }),
                  let scope = items.first(where: { $0.name == "scope" })?.value,
                  scope.count == 64, scope.allSatisfy({ "0123456789abcdef".contains($0) }),
                  let postID = items.first(where: { $0.name == "post" })?.value, !postID.isEmpty, postID.count <= 200
            else { return nil }
            let comment = items.first(where: { $0.name == "comment" })
            if let comment, comment.value?.isEmpty != false || (comment.value?.count ?? 0) > 200 { return nil }
            self.accountScope = scope; self.postID = postID; self.commentID = comment?.value
            expectedRevision = nil
        }

        private static func scope(_ accountID: String) -> String {
            SHA256.hash(data: Data(("nexus-feed-source-v1:" + accountID).utf8)).map { String(format: "%02x", $0) }.joined()
        }
    }

    public struct Attachment: Codable, Equatable, Sendable, Identifiable {
        public let media: FeedMedia
        public let isVoice: Bool
        public let duration: Double?
        public var id: String { media.id }
        public init(media: FeedMedia, isVoice: Bool = false, duration: Double? = nil) {
            self.media = media; self.isVoice = isVoice; self.duration = duration ?? media.durationSeconds
        }
    }

    public let source: Source
    public let author: FeedAuthor
    public let title: String
    public let text: String
    public let createdAt: Date
    public let editedAt: Date?
    public let attachments: [Attachment]
    public let sticker: FeedCommentSticker?
    public let reply: FeedCommentQuote?
    public let isRussian: Bool

    public var sourceURL: URL { source.url }
    public var kindTitle: String { source.commentID == nil ? (isRussian ? "Публикация" : "Post") : (isRussian ? "Комментарий" : "Comment") }
    public var sourceTitle: String { isRussian ? "Открыть в ленте" : "Open in Feed" }
    public var plainText: String {
        ["\(kindTitle) · \(author.name) · Nexus", title, text, sourceURL.absoluteString]
            .filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    public static func post(_ post: FeedPost, context: FeedContext, locale: Locale) -> Self {
        let russian = locale.language.languageCode?.identifier == "ru"
        var text = post.body
        if let poll = post.poll {
            text += (text.isEmpty ? "" : "\n\n") + poll.question + "\n"
                + poll.options.map { "• " + $0.text }.joined(separator: "\n")
        }
        return Self(source: Source(accountID: context.accountID, postID: post.id, expectedRevision: post.serverPostRevision), author: post.author,
                    title: post.title, text: text, createdAt: post.createdAt, editedAt: post.editedAt,
                    attachments: post.media.map { Attachment(media: $0) }, sticker: nil, reply: nil, isRussian: russian)
    }

    public static func comment(_ comment: FeedComment, in post: FeedPost, context: FeedContext, locale: Locale) -> Self {
        Self(source: Source(accountID: context.accountID, postID: post.id, commentID: comment.id, expectedRevision: comment.serverRevision),
             author: comment.author, title: post.title.isEmpty ? String(post.body.prefix(180)) : post.title,
             text: comment.body, createdAt: comment.createdAt, editedAt: comment.editedAt,
             attachments: comment.media.map { Attachment(media: $0) }
                + (comment.voice.map { [Attachment(media: $0.media, isVoice: true, duration: $0.duration)] } ?? []),
             sticker: comment.sticker, reply: comment.reply, isRussian: locale.language.languageCode?.identifier == "ru")
    }
}

/// Public wrappers keep implementation views inside the Feed module.
public struct FeedForwardStickerView: View {
    let sticker: FeedCommentSticker
    public init(sticker: FeedCommentSticker) { self.sticker = sticker }
    public var body: some View { FeedCommentStickerView(sticker: sticker, size: 512) }
}

public struct FeedForwardSourceView: View {
    let store: NexusFeedStore
    let source: FeedForwardPayload.Source
    let onClose: () -> Void
    let onForward: @MainActor (FeedForwardPayload) -> Void
    public init(store: NexusFeedStore, source: FeedForwardPayload.Source, onClose: @escaping () -> Void,
                onForward: @escaping @MainActor (FeedForwardPayload) -> Void) {
        self.store = store; self.source = source; self.onClose = onClose; self.onForward = onForward
    }
    public var body: some View {
        FeedPostDetailView(store: store, postID: source.postID, onShare: { _ in }, onForward: onForward,
                           onClose: onClose, initialCommentID: source.commentID)
    }
}
