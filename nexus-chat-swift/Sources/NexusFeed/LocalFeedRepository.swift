import Foundation
import AVFoundation
import ImageIO

/// A local-only account store. All file I/O stays on this actor; failed writes
/// leave the previous in-memory and on-disk snapshots intact.
public actor LocalFeedRepository: FeedRepository {
    public nonisolated let context: FeedContext
    public nonisolated let storageMode: FeedStorageMode = .local
    public static let maximumPhotoBytes = 12 * 1024 * 1024
    public static let maximumPhotoCount = 6
    public static let maximumManifestBytes = 64 * 1024 * 1024
    private let directoryURL: URL
    private let seedPosts: [FeedPost]
    private var state: Document?

    private struct Document: Codable {
        var schema = 1
        let accountID: String
        let ownerID: String
        var posts: [FeedPost]
        var snapshot: FeedAccountSnapshot
        var media: [FeedMedia] = []
        var commentDrafts: [String: FeedCommentDraft]?
    }
    private struct Cursor: Codable {
        let accountID: String
        let query: FeedQuery
        let interests: Set<FeedCategory>
        let cutoff: Date
        let rank: Int
        let date: Date
        let id: String
    }

    public init(context: FeedContext, directoryURL: URL, seedPosts: [FeedPost] = []) {
        self.context = context
        let encoded = context.accountID.utf8.map { String(format: "%02x", $0) }.joined()
        self.directoryURL = directoryURL.resolvingSymlinksInPath().appendingPathComponent("account-" + encoded, isDirectory: true)
        self.seedPosts = seedPosts
    }

    public func loadSnapshot() throws -> FeedAccountSnapshot { try load().snapshot }

    public func page(query: FeedQuery, cursor: FeedCursor?, limit: Int) throws -> FeedPage {
        let document = try load()
        let decoded: Cursor?
        if let cursor {
            guard cursor.value.utf8.count < 16_384,
                  let data = Data(base64Encoded: cursor.value),
                  let value = try? JSONDecoder().decode(Cursor.self, from: data),
                  value.accountID == context.accountID,
                  value.query == query,
                  value.interests == document.snapshot.preferences.interests
            else { throw FeedError.staleCursor }
            decoded = value
        } else { decoded = nil }
        let cutoff = decoded?.cutoff ?? Date()
        let values = filtered(document, query: query).filter { post in
            guard post.createdAt <= cutoff else { return false }
            guard let decoded else { return true }
            let rank = rank(post, preferences: document.snapshot.preferences, query: query)
            if rank != decoded.rank { return rank < decoded.rank }
            if post.createdAt != decoded.date { return post.createdAt < decoded.date }
            return post.id < decoded.id
        }
        let size = max(1, min(limit, 100))
        let items = Array(values.prefix(size))
        var next: FeedCursor?
        if values.count > size, let last = items.last {
            let value = Cursor(accountID: context.accountID, query: query,
                               interests: document.snapshot.preferences.interests, cutoff: cutoff,
                               rank: rank(last, preferences: document.snapshot.preferences, query: query),
                               date: last.createdAt, id: last.id)
            next = FeedCursor(try JSONEncoder().encode(value).base64EncodedString())
        }
        return FeedPage(items: items.map { projected($0, document: document) }, nextCursor: next)
    }

    public func post(id: String) throws -> FeedPost {
        let document = try load()
        guard let post = document.posts.first(where: { $0.id == id }) else { throw FeedError.notFound }
        return projected(post, document: document)
    }

    public func perform(_ action: FeedAction) throws -> FeedAccountSnapshot {
        var document = try load()
        var mediaToDelete: [FeedMedia] = []
        func index(_ id: String) throws -> Int {
            guard let value = document.posts.firstIndex(where: { $0.id == id }) else { throw FeedError.notFound }
            return value
        }
        func requireVisible(_ post: FeedPost) throws {
            guard !post.isRemoved, !document.snapshot.preferences.blockedAuthorIDs.contains(post.author.id)
            else { throw FeedError.notFound }
        }
        switch action {
        case let .setLike(id, value):
            let i = try index(id); try requireVisible(document.posts[i])
            if value { document.posts[i].reactions.select(.heart) }
            else if document.posts[i].selectedReaction == .heart { document.posts[i].reactions.select(nil) }
            syncLegacyLike(&document.posts[i])
        case let .setReaction(id, reaction):
            let i = try index(id); try requireVisible(document.posts[i])
            document.posts[i].reactions.select(reaction)
            syncLegacyLike(&document.posts[i])
        case let .setCommentReaction(id, commentID, reaction):
            let i = try index(id); try requireVisible(document.posts[i])
            guard let c = document.posts[i].comments.firstIndex(where: { $0.id == commentID && !$0.isDeleted }) else { throw FeedError.notFound }
            document.posts[i].comments[c].reactions.select(reaction)
        case let .editComment(id, commentID, body):
            let i = try index(id); try requireVisible(document.posts[i])
            guard let c = document.posts[i].comments.firstIndex(where: { $0.id == commentID && !$0.isDeleted }) else { throw FeedError.notFound }
            guard document.posts[i].comments[c].author.id == context.userID else { throw FeedError.permissionDenied }
            let comment = document.posts[i].comments[c]
            let text = try validatedText(body, maximum: FeedCommentLimits.maximumTextLength,
                                         required: comment.media.isEmpty && comment.sticker == nil && comment.voice == nil)
            document.posts[i].comments[c].body = text
            document.posts[i].comments[c].editedAt = Date()
        case let .deleteOwnComment(id, commentID):
            let i = try index(id); try requireVisible(document.posts[i])
            guard let c = document.posts[i].comments.firstIndex(where: { $0.id == commentID }) else { throw FeedError.notFound }
            guard document.posts[i].comments[c].author.id == context.userID else { throw FeedError.permissionDenied }
            let candidates = document.posts[i].comments[c].ownedMedia
            document.posts[i].comments[c].body = ""
            document.posts[i].comments[c].media = []
            document.posts[i].comments[c].voice = nil
            document.posts[i].comments[c].sticker = nil
            document.posts[i].comments[c].reactions = []
            document.posts[i].comments[c].deletedAt = document.posts[i].comments[c].deletedAt ?? Date()
            if document.posts[i].acceptedAnswerID == commentID { document.posts[i].acceptedAnswerID = nil }
            mediaToDelete = removeUnreferenced(candidates, document: &document)
        case let .vote(id, optionID):
            let i = try index(id); try requireVisible(document.posts[i])
            guard var poll = document.posts[i].poll else { throw FeedError.notFound }
            if let optionID, !poll.options.contains(where: { $0.id == optionID }) { throw FeedError.notFound }
            if poll.selectedOptionID != optionID {
                if let previous = poll.options.firstIndex(where: { $0.id == poll.selectedOptionID }) {
                    poll.options[previous].voteCount = max(0, poll.options[previous].voteCount - 1)
                }
                if let selected = poll.options.firstIndex(where: { $0.id == optionID }) { poll.options[selected].voteCount += 1 }
                poll.selectedOptionID = optionID; document.posts[i].poll = poll
            }
        case let .rememberSearch(text):
            let value = try validatedText(text, maximum: 200, required: false)
            if !value.isEmpty {
                document.snapshot.preferences.recentSearches.removeAll { $0.caseInsensitiveCompare(value) == .orderedSame }
                document.snapshot.preferences.recentSearches.insert(value, at: 0)
                document.snapshot.preferences.recentSearches = Array(document.snapshot.preferences.recentSearches.prefix(20))
            }
        case .clearRecentSearches: document.snapshot.preferences.recentSearches = []
        case let .setModeScrollAnchor(mode, postID):
            if let postID, postID != "feed-top" { _ = try index(postID) }
            document.snapshot.preferences.modeScrollAnchors[mode.rawValue] = postID
        case let .setCommentScrollAnchor(postID, commentID):
            let i = try index(postID)
            if let commentID, !document.posts[i].comments.contains(where: { $0.id == commentID }) { throw FeedError.notFound }
            document.snapshot.preferences.commentScrollAnchors[postID] = commentID
        case let .setSaved(id, value):
            let i = try index(id); try requireVisible(document.posts[i])
            document.posts[i].isSaved = value
            if !value {
                for c in document.snapshot.collections.indices {
                    document.snapshot.collections[c].postIDs.removeAll { $0 == id }
                }
            }
        case let .setFollowing(authorID, value):
            guard authorID != context.userID,
                  document.posts.contains(where: { $0.author.id == authorID })
            else { throw FeedError.invalidInput("Нельзя подписаться на этого автора.") }
            update(&document.snapshot.preferences.followedAuthorIDs, authorID, value)
        case let .setFollowingCommunity(communityID, value):
            guard document.posts.contains(where: { $0.community?.id == communityID }) else {
                throw FeedError.invalidInput("Сообщество не найдено в локальной ленте.")
            }
            update(&document.snapshot.preferences.followedCommunityIDs, communityID, value)
        case let .updatePost(id, title, body, tags, media):
            let i = try index(id); let post = document.posts[i]
            guard post.author.id == context.userID else { throw FeedError.permissionDenied }
            try requireVisible(post)
            let title = try validatedText(title, maximum: 140, required: post.kind == .question)
            let body = try validatedText(body, maximum: 8_000, required: false)
            let updatedMedia = media ?? post.media
            try validateOwnedMedia(updatedMedia, document: document)
            guard !title.isEmpty || !body.isEmpty || !updatedMedia.isEmpty || post.poll != nil,
                  tags.count <= 5, tags.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.count <= 32 })
            else { throw FeedError.invalidInput("Добавьте текст; допускается не больше 5 тем.") }
            document.posts[i].title = title
            document.posts[i].body = body
            document.posts[i].tags = Array(Set(tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })).sorted()
            document.posts[i].editedAt = Date()
            document.posts[i].media = updatedMedia
            mediaToDelete = removeUnreferenced(post.media, document: &document)
            audit(&document, postID: id, action: "post.edited", note: "")
        case let .deleteOwnPost(id):
            let i = try index(id)
            guard document.posts[i].author.id == context.userID else { throw FeedError.permissionDenied }
            if document.posts[i].deletedAt == nil {
                document.posts[i].isRemoved = true
                document.posts[i].deletedAt = Date()
                let candidates = document.posts[i].media
                    + document.posts[i].comments.flatMap(\.ownedMedia)
                    + (document.commentDrafts?[id]?.ownedMedia ?? [])
                document.posts[i].media = []
                for c in document.posts[i].comments.indices {
                    document.posts[i].comments[c].media = []; document.posts[i].comments[c].voice = nil
                }
                document.commentDrafts?.removeValue(forKey: id)
                mediaToDelete = removeUnreferenced(candidates, document: &document)
                audit(&document, postID: id, action: "post.deleted", note: "")
            }
        case let .setHidden(id, value):
            _ = try index(id)
            update(&document.snapshot.preferences.hiddenPostIDs, id, value)
        case let .setNotInterested(id, value):
            _ = try index(id)
            update(&document.snapshot.preferences.notInterestedPostIDs, id, value)
        case let .setBlocked(authorID, value):
            guard authorID != context.userID,
                  document.posts.contains(where: { $0.author.id == authorID })
            else { throw FeedError.invalidInput("Нельзя заблокировать этого автора.") }
            update(&document.snapshot.preferences.blockedAuthorIDs, authorID, value)
        case let .setInterests(values):
            document.snapshot.preferences.interests = values
        case let .addComment(id, body):
            let draft = FeedCommentDraft(postID: id, body: body)
            mediaToDelete = try appendComment(draft, document: &document)
        case let .submitComment(draft):
            mediaToDelete = try appendComment(draft, document: &document)
        case let .acceptAnswer(id, commentID):
            let i = try index(id); let post = document.posts[i]
            try requireVisible(post)
            guard post.kind == .question,
                  post.author.id == context.userID || permits(.moderator, communityID: post.community?.id, category: post.category, document: document)
            else { throw FeedError.permissionDenied }
            if let commentID, !post.comments.contains(where: { $0.id == commentID && $0.postID == id && !$0.isDeleted }) {
                throw FeedError.notFound
            }
            document.posts[i].acceptedAnswerID = commentID
            audit(&document, postID: id, action: "answer.accepted", note: commentID ?? "Ответ не выбран")
        case let .createCollection(name):
            let name = try validatedText(name, maximum: 60, required: true)
            guard document.snapshot.collections.count < 100 else { throw FeedError.invalidInput("Не больше 100 подборок.") }
            document.snapshot.collections.append(FeedCollection(name: name))
        case let .renameCollection(id, name):
            guard let i = document.snapshot.collections.firstIndex(where: { $0.id == id }) else { throw FeedError.notFound }
            document.snapshot.collections[i].name = try validatedText(name, maximum: 60, required: true)
        case let .deleteCollection(id):
            guard document.snapshot.collections.contains(where: { $0.id == id }) else { throw FeedError.notFound }
            document.snapshot.collections.removeAll { $0.id == id }
        case let .setCollectionPost(collectionID, postID, included):
            let p = try index(postID); try requireVisible(document.posts[p])
            guard let c = document.snapshot.collections.firstIndex(where: { $0.id == collectionID }) else { throw FeedError.notFound }
            document.snapshot.collections[c].postIDs.removeAll { $0 == postID }
            if included {
                document.snapshot.collections[c].postIDs.append(postID)
                document.posts[p].isSaved = true
            }
        case let .setCuratorPick(id, value):
            let i = try index(id); let post = document.posts[i]
            guard permits(.curator, communityID: post.community?.id, category: post.category, document: document) else { throw FeedError.permissionDenied }
            try requireVisible(post)
            document.posts[i].isCuratorPick = value
            audit(&document, postID: id, action: value ? "curator.added" : "curator.removed", note: "")
        case let .report(id, reason, note):
            let i = try index(id); try requireVisible(document.posts[i])
            let note = try validatedText(note, maximum: 1_000, required: false)
            if document.snapshot.reports.contains(where: {
                $0.postID == id && $0.reporterID == context.userID && ($0.status == .open || $0.status == .appealed)
            }) { throw FeedError.invalidInput("Жалоба уже ожидает рассмотрения.") }
            let report = FeedReport(id: UUID().uuidString, postID: id, reporterID: context.userID,
                                    reason: reason, note: note, createdAt: Date(), status: .open)
            document.snapshot.reports.append(report)
            audit(&document, postID: id, reportID: report.id, action: "report.created", note: reason.rawValue + ": " + note)
        case let .resolveReport(id, decision, note):
            guard let r = document.snapshot.reports.firstIndex(where: { $0.id == id }) else { throw FeedError.notFound }
            let p = try index(document.snapshot.reports[r].postID)
            let post = document.posts[p]
            guard permits(.moderator, communityID: post.community?.id, category: post.category, document: document) else { throw FeedError.permissionDenied }
            let note = try validatedText(note, maximum: 1_000, required: true)
            let status = document.snapshot.reports[r].status
            guard status == .open || status == .appealed else { throw FeedError.invalidInput("Жалоба уже рассмотрена.") }
            if decision == .restore {
                guard status == .appealed else { throw FeedError.invalidInput("Восстановление доступно при обжаловании.") }
                guard post.deletedAt == nil else { throw FeedError.invalidInput("Публикацию удалил её автор.") }
            }
            switch decision {
            case .dismiss: document.snapshot.reports[r].status = .dismissed
            case .remove: document.snapshot.reports[r].status = .removed; document.posts[p].isRemoved = true
            case .restore: document.snapshot.reports[r].status = .restored; document.posts[p].isRemoved = false
            }
            document.snapshot.reports[r].resolutionNote = note
            audit(&document, postID: post.id, reportID: id, action: "report." + decision.rawValue, note: note)
        case let .appealReport(id, note):
            guard let r = document.snapshot.reports.firstIndex(where: { $0.id == id }) else { throw FeedError.notFound }
            let report = document.snapshot.reports[r]
            let p = try index(report.postID)
            guard report.reporterID == context.userID || document.posts[p].author.id == context.userID else { throw FeedError.permissionDenied }
            guard report.status == .dismissed || report.status == .removed else { throw FeedError.invalidInput("Это решение пока нельзя обжаловать.") }
            guard report.appealNote == nil else { throw FeedError.invalidInput("Обжалование уже отправлено.") }
            let note = try validatedText(note, maximum: 1_000, required: true)
            document.snapshot.reports[r].appealNote = note
            document.snapshot.reports[r].status = .appealed
            audit(&document, postID: report.postID, reportID: id, action: "report.appealed", note: note)
        case let .grantRole(userID, role, communityID, category):
            guard permits(.administrator, communityID: communityID, category: category, document: document) else { throw FeedError.permissionDenied }
            guard role != .owner || communityID != nil else { throw FeedError.invalidInput("Владелец назначается конкретному сообществу.") }
            let userID = try validatedText(userID, maximum: 128, required: true)
            let assignment = FeedRoleAssignment(role: role, communityID: communityID, category: category)
            if !document.snapshot.roleGrants.contains(where: { $0.userID == userID && $0.assignment == assignment }) {
                document.snapshot.roleGrants.append(FeedAccessGrant(userID: userID, assignment: assignment))
                audit(&document, postID: "", action: "role.granted", note: "\(userID):\(role.rawValue):\(communityID ?? "local"):\(category?.rawValue ?? "all")")
            }
        case let .revokeRole(grantID):
            guard let grant = document.snapshot.roleGrants.first(where: { $0.id == grantID }) else { throw FeedError.notFound }
            guard permits(.administrator, communityID: grant.assignment.communityID, category: grant.assignment.category, document: document) else { throw FeedError.permissionDenied }
            document.snapshot.roleGrants.removeAll { $0.id == grantID }
            audit(&document, postID: "", action: "role.revoked", note: "\(grant.userID):\(grant.assignment.role.rawValue)")
        }
        try commit(document)
        deleteFiles(mediaToDelete)
        return document.snapshot
    }

    public func saveDraft(_ draft: FeedDraft) throws {
        var document = try load()
        try validateDraft(draft, document: document, publishing: false)
        let previous = document.snapshot.draft.media
        document.snapshot.draft = draft
        let garbage = removeUnreferenced(previous, document: &document)
        try commit(document)
        deleteFiles(garbage)
    }

    public func loadCommentDraft(postID: String) throws -> FeedCommentDraft {
        let document = try load()
        guard document.posts.contains(where: { $0.id == postID && !$0.isRemoved }) else { throw FeedError.notFound }
        return document.commentDrafts?[postID] ?? FeedCommentDraft(postID: postID)
    }

    public func saveCommentDraft(_ draft: FeedCommentDraft) throws {
        var document = try load()
        if let sent = document.posts.lazy.flatMap(\.comments).first(where: { $0.id == draft.id }) {
            guard sent.postID == draft.postID, sent.author.id == context.userID else { throw FeedError.permissionDenied }
            // A debounced UI save arriving after commit must not resurrect a
            // sent draft or become a second submission on the next launch.
            return
        }
        try validateComment(draft, document: document, submitting: false)
        var drafts = document.commentDrafts ?? [:]
        let previous = drafts[draft.postID]?.ownedMedia ?? []
        if draft.isEmpty {
            drafts.removeValue(forKey: draft.postID)
        } else {
            guard drafts[draft.postID] != nil || drafts.count < FeedCommentLimits.maximumSavedDrafts else {
                throw FeedError.invalidInput("Сохранено 20 черновиков комментариев. Отправьте или очистите один из них.")
            }
            drafts[draft.postID] = draft
        }
        document.commentDrafts = drafts
        let garbage = removeUnreferenced(previous, document: &document)
        try commit(document)
        deleteFiles(garbage)
    }

    private func appendComment(_ draft: FeedCommentDraft, document: inout Document) throws -> [FeedMedia] {
        guard let index = document.posts.firstIndex(where: { $0.id == draft.postID }) else { throw FeedError.notFound }
        // Retry the same client identity after an uncertain completion without
        // creating a second comment or transferring it to another publication.
        if let existing = document.posts.lazy.flatMap(\.comments).first(where: { $0.id == draft.id }) {
            guard existing.postID == draft.postID, existing.author.id == context.userID,
                  existing.body == draft.body.trimmingCharacters(in: .whitespacesAndNewlines),
                  existing.media == draft.media, existing.sticker == draft.sticker, existing.voice == draft.voice,
                  existing.reply?.commentID == draft.replyToCommentID, !existing.isDeleted else {
                throw FeedError.invalidInput("Этот комментарий уже отправлен с другим содержимым.")
            }
            return []
        }
        try validateComment(draft, document: document, submitting: true)
        guard document.posts[index].comments.count < 1_000 else {
            throw FeedError.invalidInput("Достигнут предел комментариев локального режима.")
        }
        let reply = draft.replyToCommentID.flatMap { id in document.posts[index].comments.first { $0.id == id } }.map { source in
            FeedCommentQuote(commentID: source.id, authorName: source.author.name, text: String(source.body.prefix(240)))
        }
        document.posts[index].comments.append(FeedComment(
            id: draft.id, postID: draft.postID, author: currentAuthor,
            body: draft.body.trimmingCharacters(in: .whitespacesAndNewlines), media: draft.media, sticker: draft.sticker, voice: draft.voice, reply: reply))
        var candidates: [FeedMedia] = []
        if document.commentDrafts?[draft.postID]?.id == draft.id {
            candidates = document.commentDrafts?[draft.postID]?.ownedMedia ?? []
            document.commentDrafts?.removeValue(forKey: draft.postID)
        }
        return removeUnreferenced(candidates, document: &document)
    }

    private func validateComment(_ draft: FeedCommentDraft, document: Document, submitting: Bool) throws {
        guard UUID(uuidString: draft.id) != nil else { throw FeedError.invalidInput("Некорректный комментарий.") }
        guard let post = document.posts.first(where: { $0.id == draft.postID }), !post.isRemoved,
              !document.snapshot.preferences.blockedAuthorIDs.contains(post.author.id) else { throw FeedError.notFound }
        _ = try validatedText(draft.body, maximum: FeedCommentLimits.maximumTextLength, required: false)
        guard draft.media.count <= FeedCommentLimits.maximumPhotoCount,
              Set(draft.media.map(\.id)).count == draft.media.count,
              (draft.sticker == nil || draft.media.isEmpty),
              draft.voice == nil || (draft.media.isEmpty && draft.sticker == nil) else {
            throw FeedError.invalidInput("Добавьте до 4 фотографий, один стикер или голосовую запись.")
        }
        for media in draft.media {
            guard ["jpg", "png"].contains(URL(fileURLWithPath: media.relativePath).pathExtension),
                  document.media.contains(media) else { throw FeedError.permissionDenied }
            _ = try mediaURL(media)
        }
        if let voice = draft.voice {
            guard voice.duration.isFinite, voice.duration > 0,
                  voice.duration <= FeedCommentLimits.maximumVoiceSeconds + 0.25,
                  voice.media.byteCount <= FeedCommentLimits.maximumVoiceBytes,
                  voice.media.relativePath == voice.id + ".m4a",
                  voice.waveform.count <= FeedCommentLimits.maximumWaveformSamples,
                  voice.waveform.allSatisfy({ $0.isFinite && (0...1).contains($0) }),
                  document.media.contains(voice.media) else { throw FeedError.permissionDenied }
            _ = try mediaURL(voice.media)
        }
        if let id = draft.replyToCommentID, !post.comments.contains(where: { $0.id == id && (!$0.isDeleted || !submitting) }) { throw FeedError.notFound }
        if submitting, draft.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && draft.media.isEmpty && draft.sticker == nil && draft.voice == nil { throw FeedError.invalidInput("Добавьте текст, фотографию, стикер или голосовую запись.") }
    }

    public func publish(_ draft: FeedDraft) throws -> FeedPost {
        var document = try load()
        // The draft ID is the publication identity across retries/relaunches.
        if let existing = document.posts.first(where: { $0.id == draft.id }) {
            guard existing.author.id == context.userID else { throw FeedError.permissionDenied }
            return projected(existing, document: document)
        }
        try validateDraft(draft, document: document, publishing: true)
        guard document.posts.count < 10_000 else { throw FeedError.invalidInput("Достигнут предел публикаций локального режима.") }
        let post = FeedPost(id: draft.id, author: currentAuthor, community: draft.community,
                            kind: draft.kind, category: draft.category,
                            title: draft.title.trimmingCharacters(in: .whitespacesAndNewlines),
                            body: draft.body.trimmingCharacters(in: .whitespacesAndNewlines),
                            tags: Array(Set(draft.tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })).sorted(),
                            media: draft.media, poll: draft.poll)
        document.posts.append(post)
        if document.snapshot.draft.id == draft.id { document.snapshot.draft = FeedDraft() }
        try commit(document)
        return projected(post, document: document)
    }

    public func importPhoto(data: Data, width: Int, height: Int) throws -> FeedMedia {
        var document = try load()
        guard !data.isEmpty, data.count <= Self.maximumPhotoBytes,
              width > 0, height > 0, width <= 16_384, height <= 16_384,
              document.media.reduce(0, { $0 + $1.byteCount }) + data.count <= 256 * 1024 * 1024
        else { throw FeedError.invalidInput("Фото должно быть не больше 12 МБ. Локальное хранилище ограничено 256 МБ.") }
        let fileExtension: String
        if data.starts(with: [0xff, 0xd8, 0xff]) { fileExtension = "jpg" }
        else if data.starts(with: [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]) { fileExtension = "png" }
        else { throw FeedError.invalidInput("Поддерживаются подготовленные фото JPEG и PNG.") }
        let id = UUID().uuidString
        let media = FeedMedia(id: id, relativePath: id + "." + fileExtension,
                              width: width, height: height, byteCount: data.count)
        let url = try ownedURL(media)
        do { try data.write(to: url, options: .atomic) } catch { throw FeedError.storage }
        document.media.append(media)
        do { try commit(document) }
        catch { try? FileManager.default.removeItem(at: url); throw error }
        return media
    }

    public func importMedia(data: Data, kind: FeedMediaKind, mimeType: String) async throws -> FeedMedia {
        if kind == .photo {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int else {
                throw FeedError.invalidInput("Не удалось прочитать фотографию.")
            }
            return try importPhoto(data: data, width: width, height: height)
        }
        let extensions = ["video/mp4": "mp4", "video/quicktime": "mov", "audio/mp4": "m4a", "audio/mpeg": "mp3", "audio/wav": "wav", "audio/x-wav": "wav"]
        guard let ext = extensions[mimeType], mimeType.hasPrefix(kind == .video ? "video/" : "audio/"),
              !data.isEmpty, data.count <= 64 * 1024 * 1024 else {
            throw FeedError.invalidInput("Поддерживаются видео MP4/MOV и аудио M4A/MP3/WAV до 64 МБ.")
        }
        let initial = try load()
        guard initial.media.reduce(0, { $0 + $1.byteCount }) + data.count <= 256 * 1024 * 1024 else { throw FeedError.storage }
        let id = UUID().uuidString
        let placeholder = FeedMedia(id: id, relativePath: id + "." + ext, width: 0, height: 0, byteCount: data.count, kind: kind)
        let url = try ownedURL(placeholder)
        do {
            try data.write(to: url, options: .atomic)
            let duration: Double
            var width = 0; var height = 0
            var waveform: [Double]?
            if kind == .audio {
                let audio = try AVAudioFile(forReading: url)
                duration = Double(audio.length) / audio.processingFormat.sampleRate
                guard (1...2).contains(audio.fileFormat.channelCount) else { throw FeedError.invalidInput("Поддерживается моно или стерео аудио.") }
                waveform = try sampledWaveform(audio)
            } else {
                let asset = AVURLAsset(url: url)
                duration = try await asset.load(.duration).seconds
                guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw FeedError.invalidInput("В файле нет видео.") }
                let size = try await track.load(.naturalSize)
                let transform = try await track.load(.preferredTransform)
                let rect = CGRect(origin: .zero, size: size).applying(transform)
                guard rect.width.isFinite, rect.height.isFinite else { throw FeedError.invalidInput("Некорректный размер видео.") }
                width = Int(abs(rect.width)); height = Int(abs(rect.height))
                guard (1...8192).contains(width), (1...8192).contains(height) else { throw FeedError.invalidInput("Некорректный размер видео.") }
            }
            guard duration.isFinite, duration > 0, duration <= 600 else { throw FeedError.invalidInput("Добавьте запись длительностью до 10 минут.") }
            try Task.checkCancellation()
            // AVAsset inspection can suspend the actor. Re-read the catalogue
            // before committing so a concurrent import or draft is retained.
            var document = try load()
            guard document.media.reduce(0, { $0 + $1.byteCount }) + data.count <= 256 * 1024 * 1024 else { throw FeedError.storage }
            let media = FeedMedia(id: id, relativePath: placeholder.relativePath, width: width, height: height, byteCount: data.count,
                                  kind: kind, durationSeconds: duration, mimeType: mimeType, waveform: waveform)
            document.media.append(media); try commit(document)
            return media
        } catch {
            try? FileManager.default.removeItem(at: url)
            if let error = error as? FeedError { throw error }
            if error is CancellationError { throw CancellationError() }
            throw FeedError.invalidInput("Не удалось прочитать медиафайл.")
        }
    }

    /// Sample short, evenly spaced PCM windows. Ten-minute imports stay
    /// bounded in memory and avoid decoding the entire recording for a preview.
    private func sampledWaveform(_ audio: AVAudioFile) throws -> [Double] {
        guard audio.length > 0, let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 1_024) else { return [] }
        var peaks: [Double] = []
        for index in 0..<64 {
            try Task.checkCancellation()
            audio.framePosition = max(0, min(audio.length - 1, AVAudioFramePosition(Double(audio.length - 1) * Double(index) / 63)))
            try audio.read(into: buffer, frameCount: min(1_024, AVAudioFrameCount(audio.length - audio.framePosition)))
            guard let channels = buffer.floatChannelData else { return [] }
            var peak: Float = 0
            for channel in 0..<Int(buffer.format.channelCount) {
                for frame in 0..<Int(buffer.frameLength) { peak = max(peak, abs(channels[channel][frame])) }
            }
            peaks.append(peak.isFinite ? min(1, Double(peak)) : 0)
        }
        return peaks
    }

    public func importVoice(data: Data, waveform: [Double]) throws -> FeedCommentVoice {
        var document = try load()
        guard !data.isEmpty, data.count <= FeedCommentLimits.maximumVoiceBytes,
              waveform.count <= FeedCommentLimits.maximumWaveformSamples,
              waveform.allSatisfy({ $0.isFinite && (0...1).contains($0) }),
              document.media.reduce(0, { $0 + $1.byteCount }) + data.count <= 256 * 1024 * 1024
        else { throw FeedError.invalidInput("Голосовая запись превышает ограничения локального хранилища.") }
        let id = UUID().uuidString
        let media = FeedMedia(id: id, relativePath: id + ".m4a", width: 0, height: 0, byteCount: data.count)
        let url = try ownedURL(media)
        do {
            try data.write(to: url, options: .atomic)
            // Inspect actual audio, not a caller-supplied duration or MIME hint.
            let audio = try AVAudioFile(forReading: url)
            let duration = Double(audio.length) / audio.processingFormat.sampleRate
            guard duration.isFinite, duration > 0,
                  duration <= FeedCommentLimits.maximumVoiceSeconds + 0.25,
                  audio.fileFormat.channelCount == 1,
                  audio.fileFormat.streamDescription.pointee.mFormatID == kAudioFormatMPEG4AAC
            else { throw FeedError.invalidInput("Запишите до 2 минут звука в формате моно AAC.") }
            let verifiedMedia = FeedMedia(id: media.id, relativePath: media.relativePath, width: 0, height: 0, byteCount: data.count, kind: .audio, durationSeconds: duration, mimeType: "audio/mp4", waveform: waveform)
            let voice = FeedCommentVoice(media: verifiedMedia, duration: duration, waveform: waveform)
            document.media.append(verifiedMedia)
            try commit(document)
            return voice
        } catch {
            try? FileManager.default.removeItem(at: url)
            if let error = error as? FeedError { throw error }
            if error is CancellationError { throw CancellationError() }
            throw FeedError.invalidInput("Не удалось прочитать голосовую запись.")
        }
    }

    public func mediaURL(_ media: FeedMedia) throws -> URL {
        let document = try load()
        guard document.media.contains(media) else { throw FeedError.permissionDenied }
        let url = try ownedURL(media)
        guard FileManager.default.fileExists(atPath: url.path) else { throw FeedError.notFound }
        return url
    }

    public func discardUnreferencedMedia(_ media: FeedMedia) throws {
        var document = try load()
        guard document.media.contains(media) else { return }
        let garbage = removeUnreferenced([media], document: &document)
        guard !garbage.isEmpty else { return }
        try commit(document)
        deleteFiles(garbage)
    }

    private func syncLegacyLike(_ post: inout FeedPost) {
        let heart = post.reactions.first { $0.kind == .heart }
        post.likeCount = heart?.count ?? 0; post.isLiked = heart?.isSelected ?? false
    }

    private func validateOwnedMedia(_ media: [FeedMedia], document: Document) throws {
        guard media.count <= Self.maximumPhotoCount, Set(media.map(\.id)).count == media.count else { throw FeedError.invalidInput("Не больше 6 вложений.") }
        for item in media {
            guard document.media.contains(item) else { throw FeedError.permissionDenied }
            _ = try mediaURL(item)
        }
    }

    private var currentAuthor: FeedAuthor { FeedAuthor(id: context.userID, name: context.displayName) }

    private func load() throws -> Document {
        if let state { return state }
        guard !context.accountID.isEmpty, context.accountID.utf8.count <= 128,
              !context.userID.isEmpty else { throw FeedError.permissionDenied }
        try prepareDirectory()
        let url = directoryURL.appendingPathComponent("feed-v1.json")
        if FileManager.default.fileExists(atPath: url.path) {
            do {
                guard url.resolvingSymlinksInPath().deletingLastPathComponent() == directoryURL,
                      (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= Self.maximumManifestBytes
                else { throw FeedError.corruptStorage }
                let data = try Data(contentsOf: url)
                var document = try JSONDecoder().decode(Document.self, from: data)
                guard document.schema == 1, document.accountID == context.accountID,
                      document.ownerID == context.userID,
                      Set(document.posts.map(\.id)).count == document.posts.count
                else { throw FeedError.corruptStorage }
                // A terminated import can leave an owned image with no draft
                // or publication reference. Reclaim it only at cold load.
                let candidates = document.media
                // Older local manifests retained photos on permanent author
                // tombstones. Release those references without touching posts
                // hidden by moderators, which may still be restored on appeal.
                var releasedTombstoneMedia = false
                for index in document.posts.indices where document.posts[index].deletedAt != nil {
                    if !document.posts[index].media.isEmpty {
                        document.posts[index].media = []
                        releasedTombstoneMedia = true
                    }
                    for c in document.posts[index].comments.indices where !document.posts[index].comments[c].ownedMedia.isEmpty {
                        document.posts[index].comments[c].media = []; document.posts[index].comments[c].voice = nil
                        releasedTombstoneMedia = true
                    }
                    if document.commentDrafts?.removeValue(forKey: document.posts[index].id) != nil {
                        releasedTombstoneMedia = true
                    }
                }
                let garbage = removeUnreferenced(candidates, document: &document)
                if !garbage.isEmpty || releasedTombstoneMedia {
                    try commit(document); deleteFiles(garbage)
                }
                state = document
                return document
            } catch { throw FeedError.corruptStorage }
        }
        var seen = Set<String>()
        let posts = seedPosts.filter { seen.insert($0.id).inserted }
        let document = Document(accountID: context.accountID, ownerID: context.userID,
                                posts: posts, snapshot: FeedAccountSnapshot())
        try commit(document)
        return document
    }

    private func commit(_ document: Document) throws {
        try Task.checkCancellation()
        do {
            try prepareDirectory()
            let data = try JSONEncoder().encode(document)
            guard data.count <= Self.maximumManifestBytes else {
                throw FeedError.invalidInput("Локальное хранилище публикаций заполнено (64 МБ).")
            }
            try data.write(to: directoryURL.appendingPathComponent("feed-v1.json"), options: .atomic)
            state = document
        } catch is CancellationError { throw CancellationError() }
        catch let error as FeedError { throw error }
        catch { throw FeedError.storage }
    }

    private func prepareDirectory() throws {
        do {
            try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            let resolved = directoryURL.resolvingSymlinksInPath().standardizedFileURL
            guard resolved == directoryURL.standardizedFileURL else { throw FeedError.permissionDenied }
            try FileManager.default.createDirectory(at: directoryURL.appendingPathComponent("media", isDirectory: true), withIntermediateDirectories: true)
        } catch let error as FeedError { throw error }
        catch { throw FeedError.storage }
    }

    private func ownedURL(_ media: FeedMedia) throws -> URL {
        guard UUID(uuidString: media.id) != nil,
              ["jpg", "png", "m4a", "mp3", "wav", "mp4", "mov"].contains(where: { media.relativePath == media.id + "." + $0 })
        else { throw FeedError.permissionDenied }
        let root = directoryURL.appendingPathComponent("media", isDirectory: true).standardizedFileURL
        let url = root.appendingPathComponent(media.relativePath).standardizedFileURL
        guard url.resolvingSymlinksInPath().deletingLastPathComponent() == root.resolvingSymlinksInPath(),
              root.resolvingSymlinksInPath().deletingLastPathComponent() == directoryURL.resolvingSymlinksInPath()
        else { throw FeedError.permissionDenied }
        return url
    }

    private func validateDraft(_ draft: FeedDraft, document: Document, publishing: Bool) throws {
        guard UUID(uuidString: draft.id) != nil else { throw FeedError.invalidInput("Некорректный черновик.") }
        _ = try validatedText(draft.title, maximum: 140, required: false)
        _ = try validatedText(draft.body, maximum: 8_000, required: false)
        guard draft.tags.count <= 5, draft.tags.allSatisfy({ !$0.isEmpty && $0.count <= 32 }),
              draft.media.count <= Self.maximumPhotoCount,
              Set(draft.media.map(\.id)).count == draft.media.count
        else { throw FeedError.invalidInput("Не больше 5 тем и 6 вложений.") }
        try validateOwnedMedia(draft.media, document: document)
        if let poll = draft.poll {
            guard (!publishing || draft.kind == .poll), UUID(uuidString: poll.id) != nil, poll.options.count <= 10, Set(poll.options.map(\.id)).count == poll.options.count,
                  poll.options.allSatisfy({ UUID(uuidString: $0.id) != nil && $0.voteCount == 0 && $0.text.count <= 100 }),
                  poll.question.count <= 300, poll.selectedOptionID == nil else { throw FeedError.invalidInput("Некорректный опрос.") }
            if publishing {
                guard poll.options.count >= 2, !poll.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      poll.options.allSatisfy({ !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
                      Set(poll.options.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }).count == poll.options.count
                else { throw FeedError.invalidInput("Добавьте вопрос и от 2 до 10 разных вариантов ответа.") }
            }
        }
        if let community = draft.community,
           !permits(.editor, communityID: community.id, category: draft.category, document: document) {
            throw FeedError.permissionDenied
        }
        if publishing {
            guard !draft.isEmpty else { throw FeedError.invalidInput("Добавьте текст или фото.") }
            if draft.kind == .photoCarousel, draft.media.isEmpty { throw FeedError.invalidInput("Добавьте хотя бы одно вложение.") }
            if draft.kind != .photoCarousel, !draft.media.isEmpty { throw FeedError.invalidInput("Для вложений выберите формат «Медиа».") }
            if draft.kind == .poll, draft.poll == nil { throw FeedError.invalidInput("Добавьте опрос.") }
            if draft.kind == .question, draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw FeedError.invalidInput("Сформулируйте вопрос в заголовке.")
            }
        }
    }

    private func filtered(_ document: Document, query: FeedQuery) -> [FeedPost] {
        let preferences = document.snapshot.preferences
        let collection = query.collectionID.flatMap { id in document.snapshot.collections.first { $0.id == id } }
        let search = query.search.trimmingCharacters(in: .whitespacesAndNewlines)
        return document.posts.filter { post in
            !post.isRemoved && !preferences.blockedAuthorIDs.contains(post.author.id)
                && !preferences.hiddenPostIDs.contains(post.id)
                && !preferences.notInterestedPostIDs.contains(post.id)
                && (query.mode != .subscriptions || preferences.followedAuthorIDs.contains(post.author.id)
                    || post.community.map { preferences.followedCommunityIDs.contains($0.id) } == true)
                && (query.category == nil || query.category == post.category)
                && (!query.savedOnly || post.isSaved)
                && (query.collectionID == nil || collection?.postIDs.contains(post.id) == true)
                && (!query.curatorPicksOnly || post.isCuratorPick)
                && (query.authorID == nil || query.authorID == post.author.id)
                && (query.tag == nil || post.tags.contains { $0.caseInsensitiveCompare(query.tag ?? "") == .orderedSame })
                && (search.isEmpty || ([post.title, post.body, post.author.name] + post.tags)
                    .contains { $0.localizedCaseInsensitiveContains(search) })
        }.sorted { lhs, rhs in
            let l = rank(lhs, preferences: preferences, query: query)
            let r = rank(rhs, preferences: preferences, query: query)
            if l != r { return l > r }
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt > rhs.createdAt }
            return lhs.id > rhs.id
        }
    }

    private func projected(_ post: FeedPost, document: Document) -> FeedPost {
        var value = post
        value.isFollowingAuthor = document.snapshot.preferences.followedAuthorIDs.contains(post.author.id)
        value.isFollowingCommunity = post.community.map { document.snapshot.preferences.followedCommunityIDs.contains($0.id) } == true
        return value
    }
    private func rank(_ post: FeedPost, preferences: FeedPreferences, query: FeedQuery) -> Int {
        query.mode == .forYou && preferences.interests.contains(post.category) ? 1 : 0
    }
    private func permits(_ role: FeedRole, communityID: String?, category: FeedCategory?, document: Document) -> Bool {
        context.permits(role, communityID: communityID, category: category) || document.snapshot.roleGrants.contains {
            $0.userID == context.userID && ($0.assignment.role == role || $0.assignment.role == .administrator
                || ($0.assignment.role == .owner && role != .administrator))
                && ($0.assignment.communityID == nil || $0.assignment.communityID == communityID)
                && ($0.assignment.category == nil || $0.assignment.category == category)
        }
    }
    private func audit(_ document: inout Document, postID: String, reportID: String? = nil, action: String, note: String) {
        document.snapshot.audit.append(FeedAuditEntry(id: UUID().uuidString, postID: postID,
            reportID: reportID, actorID: context.userID, action: action, note: note, createdAt: Date()))
    }
    private func validatedText(_ text: String, maximum: Int, required: Bool) throws -> String {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count <= maximum, !required || !value.isEmpty else {
            throw FeedError.invalidInput(required && value.isEmpty ? "Заполните текст." : "Текст слишком длинный: максимум \(maximum) символов.")
        }
        return value
    }
    private func update(_ values: inout Set<String>, _ value: String, _ included: Bool) {
        if included { values.insert(value) } else { values.remove(value) }
    }

    private func removeUnreferenced(_ candidates: [FeedMedia], document: inout Document) -> [FeedMedia] {
        let referenced = Set(document.posts.flatMap(\.media).map(\.id))
            .union(document.posts.flatMap(\.comments).flatMap(\.ownedMedia).map(\.id))
            .union(document.snapshot.draft.media.map(\.id))
            .union((document.commentDrafts ?? [:]).values.flatMap(\.ownedMedia).map(\.id))
        let garbage = candidates.filter { !referenced.contains($0.id) && document.media.contains($0) }
        let ids = Set(garbage.map(\.id))
        document.media.removeAll { ids.contains($0.id) }
        return garbage
    }
    private func deleteFiles(_ values: [FeedMedia]) {
        for media in values {
            if let url = try? ownedURL(media) { try? FileManager.default.removeItem(at: url) }
        }
    }
}
