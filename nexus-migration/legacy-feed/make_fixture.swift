import Foundation

// Test-only envelope: same persisted field names as the private legacy Document.
// Actual Feed model encoders are compiled from the protected original sources.
private struct LegacyFixture: Encodable {
    var schema = 1
    let accountID: String
    let ownerID: String
    var posts: [FeedPost]
    var snapshot: FeedAccountSnapshot
    var media: [FeedMedia]
    var commentDrafts: [String: FeedCommentDraft]?
}

@main
private struct FixtureGenerator {
    static func main() throws {
        guard CommandLine.arguments.count == 2 else {
            throw NSError(domain: "FixtureOutputRequired", code: 1)
        }
        let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        guard !FileManager.default.fileExists(atPath: output.path) else {
            throw NSError(domain: "FixtureOutputMustBeNew", code: 1)
        }
        try FileManager.default.createDirectory(at: output.appendingPathComponent("media"), withIntermediateDirectories: true)
        let photoData = Data("synthetic-photo\n".utf8)
        let audioData = Data("synthetic-audio-bytes-not-playable\n".utf8)
        let photoID = "A1D224EE-72EE-4693-B57F-D2BB9ED97696"
        let audioID = "A1D224EE-72EE-4693-B57F-D2BB9ED97697"
        let photo = FeedMedia(id: photoID, relativePath: photoID + ".jpg", width: 2, height: 2, byteCount: photoData.count)
        let audio = FeedMedia(id: audioID, relativePath: audioID + ".m4a", width: 0, height: 0,
                              byteCount: audioData.count, kind: .audio, durationSeconds: 1.25,
                              mimeType: "audio/mp4", waveform: [0.1, 0.2, 0.7])
        let owner = FeedAuthor(id: "synthetic-owner", name: "Synthetic owner", subtitle: "Fixture")
        let comment = FeedComment(id: "comment-1", postID: "post-1", author: owner, body: "Exact draft 🫶",
                                  createdAt: Date(timeIntervalSinceReferenceDate: 812345678.125),
                                  sticker: .idea, voice: FeedCommentVoice(media: audio, duration: 1.25, waveform: [0.1, 0.2, 0.7]))
        var post = FeedPost(id: "post-1", author: owner, category: .design, body: "Synthetic Swift encoding",
                            media: [photo], createdAt: Date(timeIntervalSinceReferenceDate: 812345677.0625),
                            comments: [comment], reactions: [FeedReaction(kind: .heart, count: 4, isSelected: true)])
        post.isSaved = true
        let poll = FeedPoll(id: "6C930C86-80DC-48A9-BD03-4E8B801D4559", question: "",
                            options: [FeedPollOption(id: "1A098EFD-714E-443D-BEEF-E165B0B246EA", text: "")])
        var preferences = FeedPreferences()
        preferences.modeScrollAnchors = ["forYou": "feed-top", "subscriptions": "post-1"]
        preferences.commentScrollAnchors = ["post-1": "comment-1"]
        preferences.recentSearches = ["Draft"]
        preferences.interests = [.design]
        let snapshot = FeedAccountSnapshot(preferences: preferences,
            collections: [FeedCollection(id: "collection-1", name: "Keep", postIDs: ["post-1"])],
            draft: FeedDraft(id: "3C930C86-80DC-48A9-BD03-4E8B801D4559", kind: .poll, title: "Unfinished poll", poll: poll),
            roleGrants: [FeedAccessGrant(id: "grant-1", userID: owner.id, assignment: FeedRoleAssignment(role: .editor))])
        let document = LegacyFixture(accountID: "synthetic-учётная-запись", ownerID: owner.id,
            posts: [post], snapshot: snapshot, media: [photo, audio],
            commentDrafts: ["post-1": FeedCommentDraft(id: "5C930C86-80DC-48A9-BD03-4E8B801D4559", postID: "post-1", body: "Keep unsent", media: [photo], replyToCommentID: "comment-1")])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        try encoder.encode(document).write(to: output.appendingPathComponent("feed-v1.json"), options: .atomic)
        try photoData.write(to: output.appendingPathComponent("media/" + photo.relativePath), options: .atomic)
        try audioData.write(to: output.appendingPathComponent("media/" + audio.relativePath), options: .atomic)
    }
}
