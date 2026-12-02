import Foundation
import NexusCore
import NexusDomain
import NexusNetworking
import NexusPersistence
import Testing
@testable import NexusMessaging

@Suite("Durable ordinary attachment outbox", .serialized)
struct OrdinaryAttachmentOutboxTests {
    @Test("An HTTP 410 on the message POST cannot delete the owned staged attachment", arguments: [false, true])
    func bareOrCodedGoneIsNotAnOwnedTombstone(coded: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let db = try NexusDatabase(path: fixture.databasePath("unproven-deletion"))
        let transport = UnprovenDeletedAttachmentClient(coded: coded)
        let remote = LiveMessagingRemoteAPI(client: transport)
        let repository = MessagingRepository(context: Self.context, remote: remote, cache: db, drafts: db)
        let source = try fixture.file(name: "save.bin", bytes: [1, 2, 3])
        let draft = draft(source)
        let message = try await repository.prepareAttachment(draft)
        let ownedURL = try #require(try await repository.pendingAttachmentDraft(clientMessageID: message.clientMessageID)?.fileURL)
        guard case let .queued(retry, reason) = await repository.submitAttachment(message, draft: draft) else {
            Issue.record("An HTTP status discarded the attachment")
            return
        }
        #expect(reason == .server(status: 410, code: coded ? "committed_message_deleted" : nil, message: nil))
        guard case .queued = await repository.submitAttachment(retry, draft: draft) else {
            Issue.record("An inconclusive lookup discarded the attachment")
            return
        }
        #expect(await transport.calls == ["GET /messages/by-client-temp-id", "POST /files/upload",
                                          "POST /messages/", "GET /messages/by-client-temp-id"])
        #expect(try Data(contentsOf: ownedURL) == Data([1, 2, 3]))
        let rows = try await db.ordinaryAttachments(accountID: Self.context.accountID, chatID: Self.context.chatID)
        #expect(rows.first?.persistedMessage?.deliveryState == .queued)
    }

    @Test("A crash after enqueue restores only unsent composer slots, preserving order and metadata")
    func enqueueAtomicallyConsumesOnlyItsComposerSlotAcrossRestart() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let path = fixture.databasePath("composer-consume")
        let database = try NexusDatabase(path: path)
        let repository = makeRepository(database: database, remote: DurableAttachmentRemote(outcomes: []))
        var selections: [MessagingFileAttachmentDraft] = []
        for index in 0..<3 {
            let source = try fixture.file(name: "photo-\(index).jpg", bytes: [UInt8(index + 1)])
            selections.append(.init(kind: .photo, localFileURL: source, mimeType: "image/jpeg", fileName: "photo-\(index).jpg", caption: "caption-\(index)", width: index + 10, height: 20))
        }
        let saved = try await repository.saveComposerMediaDraft(selections, id: UUID())
        // Consume a middle slot to verify metadata is selected by original
        // slot, rather than zipping a shorter file list with the old payload.
        let queued = try await repository.prepareAttachment(.file(saved.attachments[1]))
        let reopened = try NexusDatabase(path: path)
        let restoredRepository = makeRepository(database: reopened, remote: DurableAttachmentRemote(outcomes: []))
        let restored = try #require(try await restoredRepository.loadComposerMediaDraft())
        #expect(restored.id == saved.id)
        #expect(restored.attachments.map(\.caption) == ["caption-0", "caption-2"])
        #expect(restored.attachments.map(\.width) == [10, 12])
        #expect(!FileManager.default.fileExists(atPath: saved.attachments[1].localFileURL.path))
        let pending = try await reopened.ordinaryAttachments(accountID: Self.context.accountID, chatID: Self.context.chatID)
        #expect(pending.map(\.clientMessageID) == [queued.clientMessageID])
        #expect(try Data(contentsOf: pending[0].fileURL) == Data([2]))

        _ = try await restoredRepository.prepareAttachment(.file(restored.attachments[0]))
        let remaining = try #require(try await restoredRepository.loadComposerMediaDraft())
        #expect(remaining.attachments.map(\.caption) == ["caption-2"])
        _ = try await restoredRepository.prepareAttachment(.file(remaining.attachments[0]))
        let finalDatabase = try NexusDatabase(path: path)
        let finalRepository = makeRepository(database: finalDatabase, remote: DurableAttachmentRemote(outcomes: []))
        #expect(try await finalRepository.loadComposerMediaDraft() == nil)
        #expect(try await finalDatabase.ordinaryAttachments(accountID: Self.context.accountID, chatID: Self.context.chatID).count == 3)
        #expect(try await finalDatabase.messages(accountID: Self.context.accountID, chatID: Self.context.chatID, beforeSequence: nil, limit: 10).count == 3)
    }

    @Test("A failed outbox transaction cannot consume the composer item")
    func duplicateOutboxIdentityRollsBackComposerConsumption() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let database = try NexusDatabase(path: fixture.databasePath("composer-rollback"))
        let repository = makeRepository(database: database, remote: DurableAttachmentRemote(outcomes: []))
        let firstURL = try fixture.file(name: "first.jpg", bytes: [1])
        let queued = try await repository.prepareAttachment(draft(firstURL, kind: .photo, mimeType: "image/jpeg"))
        let source = try fixture.file(name: "second.jpg", bytes: [2])
        let saved = try await repository.saveComposerMediaDraft([.init(kind: .photo, localFileURL: source, mimeType: "image/jpeg")], id: UUID())
        await #expect(throws: (any Error).self) {
            try await database.stageOrdinaryAttachment(sourceFileURL: saved.attachments[0].localFileURL, expectedByteCount: 1, message: queued, payload: Data([1]))
        }
        #expect(try await repository.loadComposerMediaDraft() == saved)
        #expect(try Data(contentsOf: saved.attachments[0].localFileURL) == Data([2]))
        #expect(try await database.ordinaryAttachments(accountID: Self.context.accountID, chatID: Self.context.chatID).count == 1)
    }

    @Test("Unsent media survives restart and moves to a separate durable outbox copy")
    func composerDraftRestoresMetadataAndSendingDoesNotDependOnOriginalFile() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let path = fixture.databasePath("composer")
        let database = try NexusDatabase(path: path)
        let repository = makeRepository(database: database, remote: DurableAttachmentRemote(outcomes: []))
        let source = try fixture.file(name: "voice.m4a", bytes: [1, 2, 3])
        let selection = MessagingFileAttachmentDraft(kind: .voice, localFileURL: source, mimeType: "audio/mp4", caption: "Draft caption", durationSeconds: 12, waveformSamples: [0.1, 0.8, 0.3])
        let saved = try await repository.saveComposerMediaDraft([selection], id: UUID())
        try FileManager.default.removeItem(at: source)
        let reopened = try NexusDatabase(path: path)
        let restoredRepository = makeRepository(database: reopened, remote: DurableAttachmentRemote(outcomes: [.success]))
        let restored = try #require(try await restoredRepository.loadComposerMediaDraft())
        #expect(restored == saved)
        #expect(restored.attachments[0].waveformSamples == [0.1, 0.8, 0.3])
        #expect(restored.attachments[0].caption == "Draft caption")
        let message = try await restoredRepository.prepareAttachment(.file(restored.attachments[0]))
        let outgoing = try #require(try await restoredRepository.pendingAttachmentDraft(clientMessageID: message.clientMessageID))
        let outboxURL = try #require(outgoing.fileURL)
        #expect(outboxURL != restored.attachments[0].localFileURL)
        try await restoredRepository.clearComposerMediaDraft(id: restored.id)
        #expect(!FileManager.default.fileExists(atPath: restored.attachments[0].localFileURL.path))
        #expect(FileManager.default.fileExists(atPath: outboxURL.path))
        guard case .accepted = await restoredRepository.submitAttachment(message, draft: outgoing) else {
            Issue.record("Clearing the composer broke its already durable outbox copy")
            return
        }
    }

    @Test("A secret context cannot read or write a plaintext composer media draft")
    func secretContextRejectsPlaintextComposerDraft() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let database = try NexusDatabase(path: fixture.databasePath("secret-composer"))
        let remote = DurableAttachmentRemote(outcomes: [])
        let ordinary = makeRepository(database: database, remote: remote)
        let source = try fixture.file(name: "private.bin", bytes: [1])
        let selection = MessagingFileAttachmentDraft(kind: .document, localFileURL: source, mimeType: "application/octet-stream")
        _ = try await ordinary.saveComposerMediaDraft([selection], id: UUID())
        let secret = MessagingRepository(context: .init(accountID: Self.context.accountID, chatID: Self.context.chatID, currentUserID: Self.context.currentUserID, chatKind: .secret), remote: remote, cache: database, drafts: database)
        #expect(try await secret.loadComposerMediaDraft() == nil)
        await #expect(throws: (any Error).self) { try await secret.saveComposerMediaDraft([selection], id: UUID()) }
        #expect(await remote.clientMessageIDs.isEmpty)
    }

    @Test("Retry reuses the durable file and exact client identity")
    func retryReusesDurableIdentity() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let database = try NexusDatabase(path: fixture.databasePath("retry"))
        let remote = DurableAttachmentRemote(outcomes: [
            .failure(.transport), .success,
        ])
        let repository = makeRepository(database: database, remote: remote)
        let source = try fixture.file(name: "source.jpg", bytes: [1, 2, 3, 4])

        let message = try await repository.prepareAttachment(
            draft(source, kind: .photo, mimeType: "image/jpeg")
        )
        let durableDraft = try #require(
            try await repository.pendingAttachmentDraft(
                clientMessageID: message.clientMessageID
            )
        )
        let durableURL = try #require(durableDraft.fileURL)
        #expect(durableURL != source)
        #expect(FileManager.default.fileExists(atPath: durableURL.path))
        let root = durableURL.deletingLastPathComponent()
            .deletingLastPathComponent()
        #expect(try root.resourceValues(forKeys: [
            .isExcludedFromBackupKey,
        ]).isExcludedFromBackup == true)
        try FileManager.default.removeItem(at: source)

        guard case let .queued(retry, reason) = await repository
            .submitAttachment(message, draft: durableDraft)
        else {
            Issue.record("Retryable upload did not remain queued")
            return
        }
        #expect(reason == .transport)
        #expect(retry.clientMessageID == message.clientMessageID)
        #expect(FileManager.default.fileExists(atPath: durableURL.path))
        #expect(try await database.ordinaryAttachments(
            accountID: Self.context.accountID,
            chatID: Self.context.chatID
        ).count == 1)

        guard case let .accepted(receipt) = await repository
            .submitAttachment(retry, draft: durableDraft)
        else {
            Issue.record("Manual retry was not accepted")
            return
        }
        #expect(receipt.clientMessageID == message.clientMessageID)
        #expect(await remote.clientMessageIDs == [
            message.clientMessageID, message.clientMessageID,
        ])
        #expect(await remote.fileURLs == [durableURL, durableURL])
        #expect(try await database.ordinaryAttachments(
            accountID: Self.context.accountID,
            chatID: Self.context.chatID
        ).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: durableURL.path))
    }

    @Test("Revoke and repository recreation recover and resume the outbox")
    @MainActor
    func revokeAndRecreateResume() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let path = fixture.databasePath("relaunch")
        let firstDatabase = try NexusDatabase(path: path)
        let firstRemote = DurableAttachmentRemote(outcomes: [
            .failure(.transport),
        ])
        let firstRepository = makeRepository(
            database: firstDatabase,
            remote: firstRemote
        )
        let firstStore = MessagingStore(
            repository: firstRepository,
            draftDebounce: .zero
        )
        let source = try fixture.file(name: "voice.m4a", bytes: [4, 3, 2, 1])
        firstStore.sendAttachment(
            draft(source, kind: .voice, mimeType: "audio/mp4")
        )
        #expect(await eventually {
            firstStore.messages.first?.deliveryState == .queued
                && !firstStore.isFlushingOutbox
        })
        let originalID = try #require(firstStore.messages.first)
            .clientMessageID
        let durableURL = try #require(
            try await firstRepository.pendingAttachmentDraft(
                clientMessageID: originalID
            )?.fileURL
        )

        firstStore.revoke()
        #expect(FileManager.default.fileExists(atPath: durableURL.path))

        let reopened = try NexusDatabase(path: path)
        let resumedRemote = DurableAttachmentRemote(outcomes: [.success])
        let resumedRepository = makeRepository(
            database: reopened,
            remote: resumedRemote
        )
        let resumedStore = MessagingStore(
            repository: resumedRepository,
            draftDebounce: .zero
        )
        resumedStore.start()
        #expect(await eventually(attempts: 400) {
            resumedStore.messages.first?.deliveryState == .accepted
        })
        #expect(resumedStore.messages.first?.clientMessageID == originalID)
        #expect(await resumedRemote.clientMessageIDs == [originalID])
        #expect(!FileManager.default.fileExists(atPath: durableURL.path))
        resumedStore.cancelAllTasks()
    }

    @Test("Permanent rejection, explicit cancel and account purge clean safely")
    func terminalCleanupBoundaries() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let database = try NexusDatabase(path: fixture.databasePath("cleanup"))
        let rejecting = DurableAttachmentRemote(outcomes: [
            .failure(.forbidden),
        ])
        let repository = makeRepository(database: database, remote: rejecting)
        let rejectedSource = try fixture.file(
            name: "rejected.bin",
            bytes: [7, 7, 7]
        )
        let rejected = try await repository.prepareAttachment(
            draft(rejectedSource)
        )
        let rejectedURL = try #require(
            try await repository.pendingAttachmentDraft(
                clientMessageID: rejected.clientMessageID
            )?.fileURL
        )
        guard case let .rejected(failed, reason) = await repository
            .submitAttachment(rejected, draft: draft(rejectedSource))
        else {
            Issue.record("Permanent rejection did not fail the row")
            return
        }
        #expect(reason == .forbidden)
        #expect(failed.deliveryState == .failed)
        #expect(!FileManager.default.fileExists(atPath: rejectedURL.path))

        let cancelSource = try fixture.file(
            name: "cancel.bin",
            bytes: [8, 8, 8]
        )
        let cancelled = try await repository.prepareAttachment(
            draft(cancelSource)
        )
        let cancelledURL = try #require(
            try await repository.pendingAttachmentDraft(
                clientMessageID: cancelled.clientMessageID
            )?.fileURL
        )
        try await repository.cancelPendingAttachment(
            clientMessageID: cancelled.clientMessageID
        )
        #expect(!FileManager.default.fileExists(atPath: cancelledURL.path))
        #expect(try await database.messages(
            accountID: Self.context.accountID,
            chatID: Self.context.chatID,
            beforeSequence: nil,
            limit: 20
        ).contains(where: {
            $0.clientMessageID == cancelled.clientMessageID
        }) == false)

        let purgeSource = try fixture.file(
            name: "purge.bin",
            bytes: [9, 9, 9]
        )
        let pending = try await repository.prepareAttachment(draft(purgeSource))
        let purgeURL = try #require(
            try await repository.pendingAttachmentDraft(
                clientMessageID: pending.clientMessageID
            )?.fileURL
        )
        try await database.purgeAccount(Self.context.accountID)
        #expect(!FileManager.default.fileExists(atPath: purgeURL.path))
        #expect(try await database.ordinaryAttachments(
            accountID: Self.context.accountID,
            chatID: Self.context.chatID
        ).isEmpty)
    }

    @Test("Database roots are isolated and janitor ignores active and symlink files")
    func databaseIsolationAndSafeJanitor() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let databaseA = try NexusDatabase(path: fixture.databasePath("a"))
        let databaseB = try NexusDatabase(path: fixture.databasePath("b"))
        let remote = DurableAttachmentRemote(outcomes: [])
        let repositoryA = makeRepository(database: databaseA, remote: remote)
        let repositoryB = makeRepository(database: databaseB, remote: remote)
        let messageA = try await repositoryA.prepareAttachment(draft(
            try fixture.file(name: "a.bin", bytes: [1])
        ))
        let messageB = try await repositoryB.prepareAttachment(draft(
            try fixture.file(name: "b.bin", bytes: [2])
        ))
        let fileA = try #require(
            try await repositoryA.pendingAttachmentDraft(
                clientMessageID: messageA.clientMessageID
            )?.fileURL
        )
        let fileB = try #require(
            try await repositoryB.pendingAttachmentDraft(
                clientMessageID: messageB.clientMessageID
            )?.fileURL
        )
        let rootA = fileA.deletingLastPathComponent()
            .deletingLastPathComponent()
        let rootB = fileB.deletingLastPathComponent()
            .deletingLastPathComponent()
        #expect(rootA != rootB)

        let old = Date(timeIntervalSinceNow: -7_200)
        try FileManager.default.setAttributes(
            [.modificationDate: old],
            ofItemAtPath: fileB.path
        )
        try FileManager.default.setAttributes(
            [.modificationDate: old],
            ofItemAtPath: fileB.deletingLastPathComponent().path
        )

        let orphan = fileA.deletingLastPathComponent().appendingPathComponent(
            "attachment-\(UUID().uuidString.lowercased())"
        )
        try Data([3]).write(to: orphan)
        try FileManager.default.setAttributes(
            [.modificationDate: old],
            ofItemAtPath: orphan.path
        )
        let foreign = try fixture.file(name: "foreign.bin", bytes: [4])
        let symlinkDirectory = rootA.appendingPathComponent(
            "account-\(UUID().uuidString.lowercased())",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: symlinkDirectory,
            withIntermediateDirectories: false
        )
        let symlink = symlinkDirectory.appendingPathComponent(
            "attachment-\(UUID().uuidString.lowercased())"
        )
        try FileManager.default.createSymbolicLink(
            at: symlink,
            withDestinationURL: foreign
        )
        try FileManager.default.setAttributes(
            [.modificationDate: old],
            ofItemAtPath: symlinkDirectory.path
        )

        _ = try NexusDatabase(path: fixture.databasePath("a"))
        #expect(FileManager.default.fileExists(atPath: fileA.path))
        #expect(FileManager.default.fileExists(atPath: fileB.path))
        #expect(!FileManager.default.fileExists(atPath: orphan.path))
        #expect(FileManager.default.fileExists(atPath: symlink.path))
        #expect(FileManager.default.fileExists(atPath: foreign.path))
    }

    @Test("Exact accepted row outside the bootstrap page is never resent")
    func acceptedResidualOutsidePageIsFinalized() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let path = fixture.databasePath("accepted-residual")
        let database = try NexusDatabase(path: path)
        let remote = DurableAttachmentRemote(outcomes: [])
        let repository = makeRepository(database: database, remote: remote)
        let pending = try await repository.prepareAttachment(draft(
            try fixture.file(name: "residual.bin", bytes: [5, 5])
        ))
        let durableURL = try #require(
            try await repository.pendingAttachmentDraft(
                clientMessageID: pending.clientMessageID
            )?.fileURL
        )
        var accepted = pending
        accepted.messageID = MessageID("accepted-before-crash")
        accepted.sequence = 1
        accepted.version = 1
        accepted.deliveryState = .accepted
        try await database.upsert([accepted])
        let newer = (2...12).map { sequence in
            Message(
                accountID: Self.context.accountID,
                chatID: Self.context.chatID,
                messageID: MessageID("newer-\(sequence)"),
                clientMessageID: ClientMessageID("newer-\(sequence)"),
                senderID: Self.context.currentUserID,
                content: .text("newer"),
                createdAt: Date(timeIntervalSince1970: TimeInterval(sequence)),
                sequence: Int64(sequence),
                version: 1,
                deliveryState: .accepted,
                isOutgoing: true
            )
        }
        try await database.upsert(newer)

        let reopened = try NexusDatabase(path: path)
        let restarted = makeRepository(database: reopened, remote: remote)
        let bootstrap = try await restarted.bootstrap(limit: 1)
        #expect(bootstrap.pendingAttachmentDrafts.isEmpty)
        #expect(await remote.clientMessageIDs.isEmpty)
        #expect(try await reopened.ordinaryAttachments(
            accountID: Self.context.accountID,
            chatID: Self.context.chatID
        ).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: durableURL.path))
    }

    @Test("A foreign sender or attachment kind retains the original upload across restart and accepts the matching retry",
          arguments: [false, true])
    func mismatchedReceiptSurvivesRestart(wrongSender: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let path = fixture.databasePath("owned-attachment")
        let database = try NexusDatabase(path: path)
        let remote = DurableAttachmentRemote(outcomes: [wrongSender ? .foreign : .wrongKind])
        let repository = makeRepository(database: database, remote: remote)
        let original = try fixture.file(name: "report.bin", bytes: [9, 3])
        let pending = try await repository.prepareAttachment(draft(original))
        let staged = try #require(try await repository.pendingAttachmentDraft(clientMessageID: pending.clientMessageID))
        let url = try #require(staged.fileURL)
        try FileManager.default.removeItem(at: original)
        guard case let .queued(_, reason) = await repository.submitAttachment(pending, draft: staged) else {
            Issue.record("Mismatched receipt released the upload"); return
        }
        #expect(reason == .decoding)
        let reopened = try NexusDatabase(path: path)
        let retry = DurableAttachmentRemote(outcomes: [.success])
        let restarted = makeRepository(database: reopened, remote: retry)
        let boot = try await restarted.bootstrap()
        let recovered = try #require(boot.pendingAttachmentDrafts[pending.clientMessageID])
        #expect(recovered.fileURL == url)
        #expect(try Data(contentsOf: url) == Data([9, 3]))
        let message = try #require(boot.messages.first { $0.clientMessageID == pending.clientMessageID })
        guard case .accepted = await restarted.submitAttachment(message, draft: recovered) else {
            Issue.record("Matching retry did not complete"); return
        }
        #expect(await retry.clientMessageIDs == [pending.clientMessageID])
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test("A colliding terminal cache row cannot release the upload at startup", arguments: [false, true])
    func terminalCollisionRetainsStagedFile(wrongSender: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let path = fixture.databasePath("terminal-collision")
        let database = try NexusDatabase(path: path)
        let remote = DurableAttachmentRemote(outcomes: [])
        let repository = makeRepository(database: database, remote: remote)
        let pending = try await repository.prepareAttachment(draft(try fixture.file(name: "local.bin", bytes: [6])))
        let url = try #require(try await repository.pendingAttachmentDraft(clientMessageID: pending.clientMessageID)?.fileURL)
        var correct = pending
        correct.messageID = MessageID("server")
        correct.deliveryState = .accepted
        correct.version = 2
        var wrong = correct
        wrong.version = 1
        if wrongSender {
            wrong = Message(accountID: correct.accountID, chatID: correct.chatID, messageID: correct.messageID,
                clientMessageID: correct.clientMessageID, senderID: UserID("other"), content: correct.content,
                createdAt: correct.createdAt, version: 1, deliveryState: .accepted, isOutgoing: true)
        } else {
            wrong.content = .media(caption: nil, attachments: [MediaAttachment(assetID: AssetID("wrong"), kind: .photo)])
        }
        try await database.upsert([wrong])
        let reopened = try NexusDatabase(path: path)
        let restarted = makeRepository(database: reopened, remote: remote)
        _ = try await restarted.bootstrap()
        #expect(try Data(contentsOf: url) == Data([6]))
        #expect(try await reopened.ordinaryAttachments(accountID: Self.context.accountID, chatID: Self.context.chatID).count == 1)
        #expect(await remote.clientMessageIDs.isEmpty)
        // The acknowledged version may lose a race to the colliding sync row.
        var stale = correct
        stale.version = 0
        await #expect(throws: NexusError.decoding) { try await reopened.finalizeOrdinaryAttachment(stale) }
        #expect(try Data(contentsOf: url) == Data([6]))
        try await reopened.upsert([correct])
        _ = try await restarted.bootstrap()
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test("Ambiguous receipt decoding and reauthentication retain the outbox")
    func ambiguousFailuresRemainRetryable() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let database = try NexusDatabase(path: fixture.databasePath("ambiguous"))
        for (offset, reason) in [NexusError.decoding, .unauthenticated]
            .enumerated()
        {
            let remote = DurableAttachmentRemote(outcomes: [
                .failure(reason), .success,
            ])
            let repository = makeRepository(database: database, remote: remote)
            let message = try await repository.prepareAttachment(draft(
                try fixture.file(name: "ambiguous-\(offset).bin", bytes: [6])
            ))
            let durable = try #require(
                try await repository.pendingAttachmentDraft(
                    clientMessageID: message.clientMessageID
                )
            )
            guard case let .queued(retry, observed) = await repository
                .submitAttachment(message, draft: durable)
            else {
                Issue.record("Ambiguous failure discarded its outbox")
                continue
            }
            #expect(observed == reason)
            #expect(FileManager.default.fileExists(
                atPath: try #require(durable.fileURL).path
            ))
            guard case .accepted = await repository.submitAttachment(
                retry,
                draft: durable
            ) else {
                Issue.record("Retry after ambiguous failure was not accepted")
                continue
            }
            #expect(await remote.clientMessageIDs == [
                message.clientMessageID, message.clientMessageID,
            ])
        }
    }

    @Test("Missing outbox directory cannot block account privacy purge")
    func missingDirectoryDoesNotBlockAccountPurge() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let database = try NexusDatabase(path: fixture.databasePath("missing-dir"))
        let repository = makeRepository(
            database: database,
            remote: DurableAttachmentRemote(outcomes: [])
        )
        let pending = try await repository.prepareAttachment(draft(
            try fixture.file(name: "missing.bin", bytes: [7])
        ))
        let durableURL = try #require(
            try await repository.pendingAttachmentDraft(
                clientMessageID: pending.clientMessageID
            )?.fileURL
        )
        try await database.saveDraft(
            "private draft",
            accountID: Self.context.accountID,
            chatID: Self.context.chatID
        )
        try FileManager.default.removeItem(
            at: durableURL.deletingLastPathComponent()
        )

        try await database.purgeAccount(Self.context.accountID)

        #expect(try await database.messages(
            accountID: Self.context.accountID,
            chatID: Self.context.chatID,
            beforeSequence: nil,
            limit: 20
        ).isEmpty)
        #expect(try await database.draft(
            accountID: Self.context.accountID,
            chatID: Self.context.chatID
        ) == nil)
        #expect(try await database.ordinaryAttachments(
            accountID: Self.context.accountID,
            chatID: Self.context.chatID
        ).isEmpty)
    }

    @Test("In-memory database teardown removes only its generated roots")
    func inMemoryRootLifecycle() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        for index in 0..<5 {
            var database: NexusDatabase? = try NexusDatabase(path: ":memory:")
            let source = try fixture.file(
                name: "memory-\(index).bin",
                bytes: [UInt8(index)]
            )
            let clientID = ClientMessageID("memory-\(index)")
            let message = Message(
                accountID: Self.context.accountID,
                chatID: Self.context.chatID,
                clientMessageID: clientID,
                senderID: Self.context.currentUserID,
                content: .media(caption: nil, attachments: [MediaAttachment(
                    assetID: AssetID(clientID.rawValue),
                    kind: .document
                )]),
                createdAt: .now,
                deliveryState: .queued,
                isOutgoing: true
            )
            let record = try await #require(database).stageOrdinaryAttachment(
                sourceFileURL: source,
                expectedByteCount: 1,
                message: message,
                payload: Data([1])
            )
            let root = record.fileURL.deletingLastPathComponent()
                .deletingLastPathComponent()
            #expect(FileManager.default.fileExists(atPath: root.path))
            database = nil
            for _ in 0..<20 { await Task.yield() }
            #expect(!FileManager.default.fileExists(atPath: root.path))
        }
    }

    @Test("Emergency purge removes generated orphan files but preserves foreign names")
    func purgeAllGeneratedOrphans() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let database = try NexusDatabase(path: fixture.databasePath("purge-all"))
        let repository = makeRepository(
            database: database,
            remote: DurableAttachmentRemote(outcomes: [])
        )
        let message = try await repository.prepareAttachment(draft(
            try fixture.file(name: "active.bin", bytes: [8])
        ))
        let active = try #require(
            try await repository.pendingAttachmentDraft(
                clientMessageID: message.clientMessageID
            )?.fileURL
        )
        let root = active.deletingLastPathComponent()
            .deletingLastPathComponent()
        let orphanDirectory = root.appendingPathComponent(
            "account-\(UUID().uuidString.lowercased())",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: orphanDirectory,
            withIntermediateDirectories: false
        )
        let orphan = orphanDirectory.appendingPathComponent(
            "attachment-\(UUID().uuidString.lowercased())"
        )
        try Data([9]).write(to: orphan)
        let foreign = root.appendingPathComponent("foreign.keep")
        try Data([10]).write(to: foreign)
        let external = try fixture.file(name: "external.keep", bytes: [11])
        let symlink = root.appendingPathComponent(
            "account-\(UUID().uuidString.lowercased())"
        )
        try FileManager.default.createSymbolicLink(
            at: symlink,
            withDestinationURL: external
        )

        try await database.purgeAllAccounts()

        #expect(!FileManager.default.fileExists(atPath: active.path))
        #expect(!FileManager.default.fileExists(atPath: orphan.path))
        #expect(FileManager.default.fileExists(atPath: foreign.path))
        #expect(FileManager.default.fileExists(atPath: symlink.path))
        #expect(FileManager.default.fileExists(atPath: external.path))
    }

    @Test("Account outbox quota rejects before staging or persisting")
    func accountQuotaRejectsAtomically() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let database = try NexusDatabase(path: fixture.databasePath("quota"))
        let repository = makeRepository(
            database: database,
            remote: DurableAttachmentRemote(outcomes: [])
        )
        for index in 0..<16 {
            _ = try await repository.prepareAttachment(draft(
                try fixture.file(name: "queued-\(index).bin", bytes: [1])
            ))
        }
        let before = try await database.ordinaryAttachments(
            accountID: Self.context.accountID,
            chatID: Self.context.chatID
        )
        #expect(before.count == 16)
        let rejectedSource = try fixture.file(
            name: "quota-rejected.bin",
            bytes: [2]
        )
        do {
            _ = try await repository.prepareAttachment(draft(rejectedSource))
            Issue.record("The seventeenth pending attachment was accepted")
        } catch let error as NexusError {
            guard case let .invalidInput(field, message) = error else {
                Issue.record("Quota returned an opaque error: \(error)")
                return
            }
            #expect(field == "attachment")
            #expect(message.contains("ожидают отправки"))
        }
        let after = try await database.ordinaryAttachments(
            accountID: Self.context.accountID,
            chatID: Self.context.chatID
        )
        #expect(after == before)
        #expect(FileManager.default.fileExists(atPath: rejectedSource.path))
        #expect(try await database.messages(
            accountID: Self.context.accountID,
            chatID: Self.context.chatID,
            beforeSequence: nil,
            limit: 100
        ).count == 16)
    }

    private static let context = MessagingContext(
        accountID: AccountID("account"),
        chatID: ChatID("chat"),
        currentUserID: UserID("me"),
        chatKind: .personal
    )

    private func makeRepository(
        database: NexusDatabase,
        remote: DurableAttachmentRemote
    ) -> MessagingRepository {
        MessagingRepository(
            context: Self.context,
            remote: remote,
            cache: database,
            drafts: database
        )
    }

    private func draft(
        _ url: URL,
        kind: MessagingFileAttachmentKind = .document,
        mimeType: String = "application/octet-stream"
    ) -> MessagingAttachmentDraft {
        .file(MessagingFileAttachmentDraft(
            kind: kind,
            localFileURL: url,
            mimeType: mimeType,
            fileName: url.lastPathComponent
        ))
    }

    @MainActor
    private func eventually(
        attempts: Int = 200,
        _ condition: @MainActor () async -> Bool
    ) async -> Bool {
        for _ in 0..<attempts {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return await condition()
    }
}

private struct Fixture {
    let directory: URL

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "NexusOrdinaryAttachmentTests-\(UUID().uuidString)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: false
        )
    }

    func databasePath(_ name: String) -> String {
        directory.appendingPathComponent("\(name).sqlite").path
    }

    func file(name: String, bytes: [UInt8]) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try Data(bytes).write(to: url)
        return url
    }

    func remove() {
        try? FileManager.default.removeItem(at: directory)
    }
}

private actor DurableAttachmentRemote: MessagingRemoteAPIProtocol {
    enum Outcome: Sendable {
        case failure(NexusError)
        case success, foreign, wrongKind
    }

    private var outcomes: [Outcome]
    private(set) var clientMessageIDs: [ClientMessageID] = []
    private(set) var fileURLs: [URL] = []

    init(outcomes: [Outcome]) { self.outcomes = outcomes }

    func fetchMessages(
        context: MessagingContext,
        before: PageCursor?,
        limit: Int
    ) async throws -> Page<Message> {
        _ = context
        _ = before
        _ = limit
        return Page(items: [], next: nil)
    }

    func sendText(
        context: MessagingContext,
        text: String,
        clientMessageID: ClientMessageID
    ) async throws -> Message {
        _ = context
        _ = text
        _ = clientMessageID
        throw NexusError.invariantViolation("unused")
    }

    func sendAttachment(
        context: MessagingContext,
        draft: MessagingAttachmentDraft,
        clientMessageID: ClientMessageID
    ) async throws -> Message {
        guard case let .file(file) = draft,
              FileManager.default.fileExists(atPath: file.localFileURL.path)
        else { throw NexusError.decoding }
        clientMessageIDs.append(clientMessageID)
        fileURLs.append(file.localFileURL)
        guard !outcomes.isEmpty else { throw NexusError.transport }
        let outcome = outcomes.removeFirst()
        switch outcome {
        case let .failure(error):
            throw error
        case .success, .foreign, .wrongKind:
            let sender: UserID
            let kind: MediaKind
            if case .foreign = outcome { sender = UserID("other") } else { sender = context.currentUserID }
            if case .wrongKind = outcome { kind = .photo } else { kind = file.kind.mediaKind }
            return Message(
                accountID: context.accountID,
                chatID: context.chatID,
                messageID: MessageID("server-\(clientMessageID.rawValue)"),
                clientMessageID: clientMessageID,
                senderID: sender,
                content: .media(
                    caption: file.caption.isEmpty ? nil : file.caption,
                    attachments: [MediaAttachment(
                        assetID: AssetID(clientMessageID.rawValue),
                        kind: kind,
                        remoteURL: URL(string: "https://cdn.nexus.test/file"),
                        fileName: file.fileName,
                        mimeType: file.mimeType
                    )]
                ),
                createdAt: Date(timeIntervalSince1970: 10),
                sequence: 10,
                version: 1,
                deliveryState: .accepted,
                isOutgoing: true
            )
        }
    }
}

private extension MessagingAttachmentDraft {
    var fileURL: URL? {
        guard case let .file(file) = self else { return nil }
        return file.localFileURL
    }
}


private actor UnprovenDeletedAttachmentClient: NexusHTTPClient {
    let coded: Bool
    var calls: [String] = []
    init(coded: Bool) { self.coded = coded }

    func send(_ request: APIRequest) throws -> HTTPResponse {
        calls.append(request.method.rawValue + " " + request.path)
        switch (request.method, request.path) {
        case (.get, "/messages/by-client-temp-id"):
            return HTTPResponse(statusCode: 404, headers: [:], body: Data())
        case (.post, "/files/upload"):
            return HTTPResponse(statusCode: 201, headers: [:], body: Data(#"{"url":"https://media.example.invalid/one"}"#.utf8))
        case (.post, "/messages/"):
            return HTTPResponse(statusCode: 410, headers: [:],
                                body: coded ? Data(#"{"code":"committed_message_deleted"}"#.utf8) : Data())
        default:
            throw NexusError.decoding
        }
    }
}
