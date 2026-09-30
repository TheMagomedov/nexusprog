import Foundation
import NexusCore
import NexusDomain
import NexusPersistence
import Testing
@testable import NexusMessaging

@Suite("Durable ordinary attachment outbox", .serialized)
struct OrdinaryAttachmentOutboxTests {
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
        case success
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
        switch outcomes.removeFirst() {
        case let .failure(error):
            throw error
        case .success:
            return Message(
                accountID: context.accountID,
                chatID: context.chatID,
                messageID: MessageID("server-\(clientMessageID.rawValue)"),
                clientMessageID: clientMessageID,
                senderID: context.currentUserID,
                content: .media(
                    caption: file.caption.isEmpty ? nil : file.caption,
                    attachments: [MediaAttachment(
                        assetID: AssetID(clientMessageID.rawValue),
                        kind: file.kind.mediaKind,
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
