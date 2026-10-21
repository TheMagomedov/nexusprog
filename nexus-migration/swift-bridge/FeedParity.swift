import Foundation
import AVFoundation

private func require(_ condition: Bool, _ message: String) throws {
    if !condition { throw Failure(message) }
}
private struct Failure: Error, CustomStringConvertible { let description: String; init(_ value: String) { description = value } }
private func rejected(_ error: FeedError, _ operation: @Sendable () async throws -> Void) async throws {
    do { try await operation(); throw Failure("Expected rejection: \(error)") }
    catch let actual as FeedError { try require(actual == error, "Wrong error: \(actual), expected \(error)") }
}

private func audioFixture(in directory: URL) throws -> Data {
    let url = directory.appendingPathComponent("codec-fixture.m4a")
    defer { try? FileManager.default.removeItem(at: url) }
    guard let format = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1),
          let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 12_000),
          let channel = buffer.floatChannelData?[0] else { throw Failure("Audio fixture allocation") }
    buffer.frameLength = 12_000
    for index in 0..<12_000 { channel[index] = Float(sin(Double(index) * 2 * .pi * 220 / 24_000) * 0.05) }
    do {
        let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: Int(kAudioFormatMPEG4AAC), AVSampleRateKey: 24_000,
            AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64_000], commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: buffer)
    }
    return try Data(contentsOf: url)
}

/// Exercises the production adapter against the existing contract using only a
/// fresh synthetic container. No app/simulator/user paths are accepted.
@main struct FeedParity {
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nexus-feed-parity-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let context = FeedContext(accountID: "аккаунт / café", userID: "me", displayName: "Я")
        let posts = (0..<35).map { index in
            FeedPost(id: "post-\(index)", author: FeedAuthor(id: "author", name: "Автор"),
                     community: FeedCommunity(id: "community", name: "Сообщество"),
                     category: index.isMultiple(of: 2) ? .technology : .design,
                     title: "Café Заметка \(index)", body: "Привет мир 👨‍👩‍👧‍👦", tags: ["Тема"],
                     createdAt: Date(timeIntervalSinceReferenceDate: 700_000_000 - Double(index)))
        }
        let legacy = LocalFeedRepository(context: context, directoryURL: root, seedPosts: posts)
        let photo = try await legacy.importPhoto(data: Data([0xff, 0xd8, 0xff, 0xe0, 0xff, 0xd9]), width: 8, height: 8)
        let savedDraft = FeedDraft(kind: .photoCarousel, title: "Черновик", body: "Импорт", media: [photo])
        try await legacy.saveDraft(savedDraft)
        let commentDraft = FeedCommentDraft(postID: "post-0", body: "Не потерять")
        try await legacy.saveCommentDraft(commentDraft)
        _ = try await legacy.perform(.setSaved(postID: "post-2", value: true))
        _ = try await legacy.perform(.rememberSearch("café"))
        let expected = try await legacy.page(query: FeedQuery(), cursor: nil, limit: 100)
        let encoded = context.accountID.utf8.map { String(format: "%02x", $0) }.joined()
        let oldURL = root.appendingPathComponent("account-" + encoded).appendingPathComponent("feed-v1.json")
        var oldBytes = try Data(contentsOf: oldURL)
        oldBytes.removeLast()
        oldBytes.append(Data((",\"future_metadata\":{\"exact\":" + String(repeating: "9", count: 400) + "}}").utf8))
        try oldBytes.write(to: oldURL)
        let repo = RustFeedRepository(context: context, directoryURL: root, seedPosts: [])
        try require(try await repo.page(query: FeedQuery(), cursor: nil, limit: 100).items == expected.items, "Import changed post projection")
        try require(try await repo.loadSnapshot().draft == savedDraft, "Import changed draft")
        try require(try await repo.loadCommentDraft(postID: "post-0") == commentDraft, "Import changed comment draft")
        let migratedPhotoURL = try await repo.mediaURL(photo)
        try require(try Data(contentsOf: migratedPhotoURL) == Data(contentsOf: try await legacy.mediaURL(photo)), "Media bytes differ")
        try require(try Data(contentsOf: oldURL) == oldBytes, "Importer modified original manifest")
        let oracleRoot = root.appendingPathComponent("oracle", isDirectory: true)
        try FileManager.default.createDirectory(at: oracleRoot, withIntermediateDirectories: false)
        try FileManager.default.copyItem(at: oldURL.deletingLastPathComponent(), to: oracleRoot.appendingPathComponent("account-" + encoded))
        let oracle = LocalFeedRepository(context: context, directoryURL: oracleRoot)
        print("PASS legacy import, Unicode identity, full DTO projection, media and immutable source")

        for query in [FeedQuery(search: "cafe"), FeedQuery(search: "ЗАМЕТКА 3"), FeedQuery(tag: "тема"), FeedQuery(savedOnly: true), FeedQuery(category: .design)] {
            try require(try await repo.page(query: query, cursor: nil, limit: 100).items == oracle.page(query: query, cursor: nil, limit: 100).items, "Query parity differs: \(query)")
        }
        var page = try await repo.page(query: FeedQuery(), cursor: nil, limit: 6)
        var identities = page.items.map(\.id)
        _ = try await repo.publish(FeedDraft(body: "Новая публикация после курсора"))
        while let cursor = page.nextCursor {
            page = try await repo.page(query: FeedQuery(), cursor: cursor, limit: 6)
            identities += page.items.map(\.id)
        }
        try require(identities == expected.items.map(\.id), "Keyset cursor drifted")
        let cursor = try await repo.page(query: FeedQuery(), cursor: nil, limit: 2).nextCursor!
        try await rejected(.staleCursor) { _ = try await repo.page(query: FeedQuery(search: "другое"), cursor: cursor, limit: 2) }
        print("PASS localized search/tags, category/saved filtering, stable pagination and cursor scope")

        for action in [FeedAction.setLike(postID: "post-0", value: true), .setReaction(postID: "post-0", reaction: .fire), .setReaction(postID: "post-0", reaction: nil),
                       .setFollowing(authorID: "author", value: true), .setFollowingCommunity(communityID: "community", value: true),
                       .setSaved(postID: "post-4", value: true), .setSaved(postID: "post-4", value: false), .setInterests([.design]), .rememberSearch("  Запрос  "), .setModeScrollAnchor(mode: .forYou, postID: "post-2")] {
            let actual = try await repo.perform(action)
            let expectedSnapshot = try await oracle.perform(action)
            try require(actual.preferences == expectedSnapshot.preferences, "Preference parity differs")
            try require(try await repo.post(id: "post-0") == oracle.post(id: "post-0"), "Reaction/follow parity differs")
        }
        for action in [FeedAction.setHidden(postID: "post-0", value: true), .setNotInterested(postID: "post-1", value: true), .setBlocked(authorID: "author", value: true),
                       .setBlocked(authorID: "author", value: false), .setHidden(postID: "post-0", value: false), .setNotInterested(postID: "post-1", value: false), .clearRecentSearches] {
            _ = try await repo.perform(action); _ = try await oracle.perform(action)
        }
        try require(try await repo.loadSnapshot().preferences == oracle.loadSnapshot().preferences, "Visibility preferences differ")
        print("PASS idempotent reactions, independent follows, interests, history and scroll anchors")

        let collection = try await repo.perform(.createCollection(name: "Избранное")).collections.last!
        _ = try await repo.perform(.renameCollection(id: collection.id, name: "Почитать"))
        _ = try await repo.perform(.setCollectionPost(collectionID: collection.id, postID: "post-3", included: true))
        try require(try await repo.page(query: FeedQuery(collectionID: collection.id), cursor: nil, limit: 10).items.map(\.id) == ["post-3"], "Collection membership failed")
        _ = try await repo.perform(.setCollectionPost(collectionID: collection.id, postID: "post-3", included: false))
        _ = try await repo.perform(.deleteCollection(id: collection.id))
        print("PASS collections create/rename/membership/delete")

        let question = try await repo.publish(FeedDraft(kind: .question, category: .questions, title: "Вопрос?", body: "Текст"))
        let first = FeedCommentDraft(postID: question.id, body: "Первый ответ")
        try await repo.saveCommentDraft(first)
        _ = try await repo.perform(.submitComment(first))
        _ = try await repo.perform(.submitComment(first))
        try await repo.saveCommentDraft(first)
        try require(try await repo.loadCommentDraft(postID: question.id).isEmpty, "Stale autosave revived published comment")
        let reply = FeedCommentDraft(postID: question.id, body: "Ответ с цитатой", replyToCommentID: first.id)
        _ = try await repo.perform(.submitComment(reply))
        _ = try await repo.perform(.setCommentReaction(postID: question.id, commentID: first.id, reaction: .heart))
        _ = try await repo.perform(.editComment(postID: question.id, commentID: first.id, body: "Исправлено"))
        _ = try await repo.perform(.acceptAnswer(postID: question.id, commentID: first.id))
        _ = try await repo.perform(.setCommentScrollAnchor(postID: question.id, commentID: reply.id))
        let comments = try await repo.post(id: question.id).comments
        try require(comments.count == 2 && comments[1].reply?.text == "Первый ответ", "Comment/reply idempotency or quote changed")
        _ = try await repo.perform(.deleteOwnComment(postID: question.id, commentID: first.id))
        try require(try await repo.post(id: question.id).acceptedAnswerID == nil, "Deleted answer not cleared")
        _ = try await repo.perform(.addComment(postID: question.id, body: "Ещё ответ"))
        print("PASS comments, autosave retirement, replies, reactions, edits, accepted answer and deletion")

        let poll = FeedPoll(question: "Какой вариант?", options: [FeedPollOption(text: "Первый"), FeedPollOption(text: "Второй")])
        let pollPost = try await repo.publish(FeedDraft(kind: .poll, body: "Опрос", poll: poll))
        _ = try await repo.perform(.vote(postID: pollPost.id, optionID: poll.options[0].id))
        _ = try await repo.perform(.vote(postID: pollPost.id, optionID: poll.options[0].id))
        try require(try await repo.post(id: pollPost.id).poll?.totalVotes == 1, "Repeated vote duplicated")
        _ = try await repo.perform(.vote(postID: pollPost.id, optionID: poll.options[1].id))
        _ = try await repo.perform(.vote(postID: pollPost.id, optionID: nil))
        try require(try await repo.post(id: pollPost.id).poll?.totalVotes == 0, "Vote retraction failed")
        print("PASS polls, vote replacement and retraction")

        let photoPost = try await repo.publish(savedDraft)
        try require(try await repo.publish(savedDraft).id == photoPost.id, "Publish not idempotent")
        try await repo.saveDraft(savedDraft)
        try require(try await repo.loadSnapshot().draft.id != savedDraft.id, "Old draft revived after publish")
        try await repo.discardUnreferencedMedia(photo)
        try require(FileManager.default.fileExists(atPath: migratedPhotoURL.path), "Referenced photo deleted")
        _ = try await repo.perform(.updatePost(postID: photoPost.id, title: "Правка", body: "После правки", tags: ["фото"]))
        try require(try await repo.post(id: photoPost.id).media == [photo], "Text edit dropped media")
        let orphan = try await repo.importPhoto(data: Data([0xff, 0xd8, 0xff, 0xe0, 0xff, 0xd9]), width: 1, height: 1)
        let orphanURL = try await repo.mediaURL(orphan)
        try await repo.discardUnreferencedMedia(orphan)
        try require(!FileManager.default.fileExists(atPath: orphanURL.path), "Orphan photo not reclaimed")
        let forged = FeedMedia(id: UUID().uuidString, relativePath: "../feed.sqlite", width: 1, height: 1, byteCount: 1)
        try await rejected(.permissionDenied) { _ = try await repo.mediaURL(forged) }
        try await rejected(.permissionDenied) { _ = try await repo.perform(.updatePost(postID: "post-0", title: "", body: "Чужое", tags: [])) }
        print("PASS publish idempotency, media ownership, edit preservation and orphan reclamation")

        let audioBytes = try audioFixture(in: root)
        let voice = try await repo.importVoice(data: audioBytes, waveform: [0, 0.25, 1])
        let voiceDraft = FeedCommentDraft(postID: "post-0", voice: voice)
        try await repo.saveCommentDraft(voiceDraft)
        _ = try await repo.perform(.submitComment(voiceDraft))
        try require(try await repo.post(id: "post-0").comments.last?.voice == voice, "Voice comment lost codec metadata")
        let audio = try await repo.importMedia(data: audioBytes, kind: .audio, mimeType: "audio/mp4")
        try require(audio.waveform?.count == 64 && (audio.durationSeconds ?? 0) > 0, "Generic audio inspection failed")
        _ = try await repo.publish(FeedDraft(kind: .photoCarousel, body: "Аудио", media: [audio]))
        let sticker = FeedCommentDraft(postID: "post-0", sticker: .hello)
        _ = try await repo.perform(.submitComment(sticker))
        try require(try await repo.post(id: "post-0").comments.last?.sticker == .hello, "Sticker comment lost")
        print("PASS real AAC voice/audio codecs, waveforms and sticker comments")

        let cancellation = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            _ = try await repo.perform(.setReaction(postID: "post-0", reaction: .wow))
        }
        do { try await cancellation.value; throw Failure("Cancelled mutation executed") }
        catch is CancellationError {}
        try require(try await repo.post(id: "post-0").selectedReaction == nil, "Cancelled write changed state")
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<12 { group.addTask { _ = try await repo.perform(.rememberSearch("parallel-\(index)")) } }
            try await group.waitForAll()
        }
        try require(try await repo.loadSnapshot().preferences.recentSearches.count == 12, "Serialized concurrent history incorrect")
        print("PASS cancellation before commit and concurrent locale-dependent mutations")

        // A second fixture connection changes only the durable CAS revision.
        // The production owner must fence the failed write, then a normal UI
        // snapshot refresh must reconcile it without replaying the mutation.
        let database = root.appendingPathComponent("rust-account-" + encoded).appendingPathComponent("feed.sqlite")
        let fixtureWriter = Process()
        fixtureWriter.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        fixtureWriter.arguments = [database.path, "UPDATE snapshots SET revision=revision+1 WHERE namespace='nexus.feed.document';"]
        try fixtureWriter.run(); fixtureWriter.waitUntilExit()
        try require(fixtureWriter.terminationStatus == 0, "CAS fixture failed")
        do { _ = try await repo.perform(.setReaction(postID: "post-0", reaction: .wow)); throw Failure("CAS conflict accepted") }
        catch let error as FeedError { try require(error == .staleCursor || error == .storage, "Wrong CAS error") }
        _ = try await repo.loadSnapshot()
        try require(try await repo.post(id: "post-0").selectedReaction == nil, "Failed write was replayed")
        _ = try await repo.perform(.setReaction(postID: "post-0", reaction: .fire))
        try require(try await repo.post(id: "post-0").selectedReaction == .fire, "Refresh did not release write fence")
        print("PASS failed CAS, refresh reconciliation and no implicit mutation retry")

        let report = try await repo.perform(.report(postID: "post-1", reason: .spam, note: "Проверка")).reports.last!
        try await rejected(.permissionDenied) { _ = try await repo.perform(.resolveReport(id: report.id, decision: .remove, note: "Решение")) }
        let snapshot = try await repo.loadSnapshot()
        try await repo.close()
        let adminContext = FeedContext(accountID: context.accountID, userID: context.userID, displayName: context.displayName, roles: [FeedRoleAssignment(role: .administrator)])
        let admin = RustFeedRepository(context: adminContext, directoryURL: root)
        try require(try await admin.loadSnapshot() == snapshot, "Restart changed snapshot")
        _ = try await admin.perform(.resolveReport(id: report.id, decision: .remove, note: "Проверено"))
        _ = try await admin.perform(.appealReport(id: report.id, note: "Пересмотреть"))
        _ = try await admin.perform(.resolveReport(id: report.id, decision: .restore, note: "Восстановлено"))
        _ = try await admin.perform(.setCuratorPick(postID: "post-2", value: true))
        let grant = try await admin.perform(.grantRole(userID: "helper", role: .moderator, communityID: "community", category: .design)).roleGrants.last!
        _ = try await admin.perform(.revokeRole(grantID: grant.id))
        _ = try await admin.perform(.deleteOwnPost(postID: question.id))
        try require(try await admin.post(id: question.id).isRemoved, "Post tombstone missing")
        print("PASS restart, permissions, reports/appeals, moderation, scoped role grants and tombstones")

        let export = root.appendingPathComponent("recovery", isDirectory: true)
        try await admin.exportRecovery(to: export)
        let exported = try String(contentsOf: export.appendingPathComponent("feed-v1.json"), encoding: .utf8)
        try require(exported.contains(String(repeating: "9", count: 400)), "Opaque numeric metadata lost")
        try require(try Data(contentsOf: oldURL) == oldBytes, "Mutations modified original legacy manifest")
        try await admin.close()
        let other = RustFeedRepository(context: FeedContext(accountID: "other", userID: "other", displayName: "Другой"), directoryURL: root)
        try require(try await other.page(query: FeedQuery(), cursor: nil, limit: 10).items.isEmpty, "Account isolation failed")
        try await other.close()
        print("PASS reverse export, unknown 400-digit fields, immutable original and account isolation")
        let longContext = FeedContext(accountID: String(repeating: "é", count: 64), userID: "long-owner", displayName: "Длинный ID")
        let longAccount = RustFeedRepository(context: longContext, directoryURL: root)
        _ = try await longAccount.perform(.rememberSearch("128 bytes"))
        try await longAccount.close()
        let longReopened = RustFeedRepository(context: longContext, directoryURL: root)
        try require(try await longReopened.loadSnapshot().preferences.recentSearches == ["128 bytes"], "Maximum-length identity did not persist")
        try await longReopened.close()
        print("PASS maximum-length Unicode account identity")
        print("Production Rust Feed adapter contract passed")
    }
}
