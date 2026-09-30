import Foundation
import NexusCore
import NexusDomain
@testable import NexusMessaging
import Testing

@Suite("Attachment draft staging")
struct AttachmentDraftStagerTests {
    @Test("staged bytes are bounded to the native draft directory and removable")
    func stagesAndDiscardsOwnedDraft() throws {
        let bytes = Data("nexus-attachment".utf8)
        let fileName = "photo-\(UUID().uuidString).jpg"
        let url = try AttachmentDraftStager.stage(
            data: bytes,
            fileName: fileName
        )
        #expect(url.deletingLastPathComponent().lastPathComponent
            == "NexusAttachmentDrafts")
        #expect(try Data(contentsOf: url) == bytes)

        let attachment = PendingFileAttachment(
            kind: .photo,
            fileURL: url,
            mimeType: "image/jpeg",
            fileName: fileName,
            byteCount: Int64(bytes.count)
        )
        AttachmentDraftStager.discard(attachment)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test("cleanup never removes an unowned file")
    func refusesToDiscardOutsideDraftDirectories() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("NexusAttachmentStagerTests", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        let url = directory.appendingPathComponent(UUID().uuidString)
        try Data("keep".utf8).write(to: url, options: .atomic)
        defer { try? FileManager.default.removeItem(at: directory) }

        AttachmentDraftStager.discard(PendingFileAttachment(
            kind: .document,
            fileURL: url,
            mimeType: "application/octet-stream",
            fileName: "keep.bin",
            byteCount: 4
        ))
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test("native draft roots support protected writes and owned cleanup")
    func ownsEveryNativeDraftDirectory() throws {
        let attachment = try AttachmentDraftStager.stage(
            data: Data("photo".utf8),
            fileName: "media-\(UUID().uuidString).jpg"
        )
        let voice = try AttachmentDraftStager.makeVoiceDraftURL()
        let videoNote = try AttachmentDraftStager.makeVideoNoteDraftURL()
        try Data("voice".utf8).write(to: voice, options: .atomic)
        try Data("video-note".utf8).write(to: videoNote, options: .atomic)

        let urls = [attachment, voice, videoNote]
        defer {
            for url in urls { AttachmentDraftStager.discardOwnedFile(at: url) }
        }
        for url in urls {
            try AttachmentDraftStager.applyCompleteFileProtection(
                toOwnedFile: url
            )
            #if os(iOS) && !targetEnvironment(simulator)
            for protectedURL in [url, url.deletingLastPathComponent()] {
                let attributes = try FileManager.default.attributesOfItem(
                    atPath: protectedURL.path
                )
                #expect(attributes[.protectionKey] as? FileProtectionType
                    == .complete)
            }
            #endif
        }
        #expect(try Data(contentsOf: voice) == Data("voice".utf8))
        #expect(try Data(contentsOf: videoNote) == Data("video-note".utf8))
        #expect(urls.allSatisfy(AttachmentDraftStager.isOwnedDraftFile))
        #expect(Set(urls.map {
            $0.deletingLastPathComponent().lastPathComponent
        }) == Set([
            "NexusAttachmentDrafts",
            "NexusVoiceDrafts",
            "NexusVideoNoteDrafts",
        ]))

        for url in urls { AttachmentDraftStager.discardOwnedFile(at: url) }
        #expect(urls.allSatisfy {
            !FileManager.default.fileExists(atPath: $0.path)
        })
    }

    @Test("a lookalike directory outside the app draft root is never owned")
    func refusesLookalikeDraftDirectory() throws {
        let container = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let lookalike = container.appendingPathComponent(
            "NexusVideoNoteDrafts",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: lookalike,
            withIntermediateDirectories: true
        )
        let url = lookalike.appendingPathComponent("foreign.mov")
        try Data("keep".utf8).write(to: url, options: .atomic)
        defer { try? FileManager.default.removeItem(at: container) }

        #expect(!AttachmentDraftStager.isOwnedDraftFile(url))
        AttachmentDraftStager.discardOwnedFile(at: url)
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test("staging rejects path traversal file names")
    func rejectsPathTraversal() {
        #expect(throws: AttachmentImportError.self) {
            _ = try AttachmentDraftStager.stage(
                data: Data("no".utf8),
                fileName: "../foreign.jpg"
            )
        }
    }

    @Test("Photos media is preflighted and copied as a file-backed draft")
    func stagesPhotoProviderFileWithoutDataInput() throws {
        let source = FileManager.default.temporaryDirectory
            .appendingPathComponent("picker-\(UUID().uuidString).jpg")
        let bytes = Data([0xFF, 0xD8, 0xFF, 0xD9])
        try bytes.write(to: source, options: .atomic)
        defer { try? FileManager.default.removeItem(at: source) }

        let draft = try AttachmentDraftStager.stageMedia(
            from: source,
            kind: .photo
        )
        defer { AttachmentDraftStager.discard(draft) }

        #expect(draft.kind == .photo)
        #expect(draft.mimeType.hasPrefix("image/"))
        #expect(draft.byteCount == Int64(bytes.count))
        #expect(AttachmentDraftStager.isOwnedDraftFile(draft.fileURL))
        #expect(try Data(contentsOf: draft.fileURL) == bytes)
    }

    @Test("Photos media exceeding the limit is rejected before staging")
    func rejectsOversizedProviderFileDuringPreflight() throws {
        let source = FileManager.default.temporaryDirectory
            .appendingPathComponent("picker-\(UUID().uuidString).mov")
        FileManager.default.createFile(atPath: source.path, contents: nil)
        let handle = try FileHandle(forWritingTo: source)
        try handle.truncate(atOffset: 9)
        try handle.close()
        defer { try? FileManager.default.removeItem(at: source) }

        #expect(throws: AttachmentImportError.tooLarge) {
            _ = try AttachmentDraftStager.stageMedia(
                from: source,
                kind: .video,
                maximumBytes: 8
            )
        }
    }
}

@Suite("Attachment draft lifetime", .serialized)
@MainActor
struct AttachmentDraftLifetimeTests {
    @Test("validation and rate-limit failures release app-owned files")
    func preparationFailuresReleaseDrafts() async throws {
        for error in [
            NexusError.invalidInput(
                field: "attachment",
                message: "Некорректное вложение"
            ),
            NexusError.rateLimited(retryAfter: .seconds(60)),
        ] {
            let url = try ownedVoiceFile()
            let repository = DraftLifetimeRepository(
                behavior: .prepareFailure(error)
            )
            let store = MessagingStore(
                repository: repository,
                draftDebounce: .zero
            )

            store.sendAttachment(draft(url))

            #expect(await eventually {
                !FileManager.default.fileExists(atPath: url.path)
                    && !store.isPreparingSend
            })
        }
    }

    @Test("terminal upload failure releases a video-note draft")
    func terminalFailureReleasesDraft() async throws {
        let url = try ownedVideoNoteFile()
        let repository = DraftLifetimeRepository(behavior: .terminalFailure)
        let store = MessagingStore(
            repository: repository,
            draftDebounce: .zero
        )

        store.sendAttachment(draft(url, kind: .videoNote))

        #expect(await eventually {
            !FileManager.default.fileExists(atPath: url.path)
                && !store.isFlushingOutbox
        })
        #expect(await repository.submissionCount == 1)
    }

    @Test("retryable transport failure retains its owned media for retry")
    func retryableFailureRetainsDraft() async throws {
        let url = try ownedVoiceFile()
        let repository = DraftLifetimeRepository(behavior: .retryableFailure)
        let store = MessagingStore(
            repository: repository,
            draftDebounce: .zero
        )

        store.sendAttachment(draft(url))

        #expect(await eventually {
            FileManager.default.fileExists(atPath: url.path)
                && store.messages.first?.deliveryState == .queued
                && !store.isFlushingOutbox
        })
        store.cancelAllTasks()
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test("cancelling preparation releases the captured photo/video draft")
    func cancellationReleasesDraft() async throws {
        let url = try AttachmentDraftStager.stage(
            data: Data("video".utf8),
            fileName: "media-\(UUID().uuidString).mov"
        )
        let repository = DraftLifetimeRepository(behavior: .suspendedPrepare)
        let store = MessagingStore(
            repository: repository,
            draftDebounce: .zero
        )

        store.sendAttachment(draft(url, kind: .video))
        #expect(await eventually { await repository.prepareCount == 1 })
        store.cancelAllTasks()

        #expect(await eventually {
            !FileManager.default.fileExists(atPath: url.path)
        })
    }

    @Test("a fail-closed send policy releases an owned draft immediately")
    func deniedPolicyReleasesDraft() throws {
        let url = try ownedVoiceFile()
        let repository = DraftLifetimeRepository(behavior: .terminalFailure)
        let store = MessagingStore(
            repository: repository,
            sendPolicy: .secretRequiresE2EE,
            draftDebounce: .zero
        )

        store.sendAttachment(draft(url))

        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    private func ownedVoiceFile() throws -> URL {
        let url = try AttachmentDraftStager.makeVoiceDraftURL()
        try Data("voice".utf8).write(to: url, options: .atomic)
        return url
    }

    private func ownedVideoNoteFile() throws -> URL {
        let url = try AttachmentDraftStager.makeVideoNoteDraftURL()
        try Data("video-note".utf8).write(to: url, options: .atomic)
        return url
    }

    private func draft(
        _ url: URL,
        kind: MessagingFileAttachmentKind = .voice
    ) -> MessagingAttachmentDraft {
        .file(MessagingFileAttachmentDraft(
            kind: kind,
            localFileURL: url,
            mimeType: kind == .voice ? "audio/mp4" : "video/quicktime",
            fileName: url.lastPathComponent,
            durationSeconds: 1,
            waveformSamples: kind == .voice ? [0.2, 0.8] : []
        ))
    }

    private func eventually(
        attempts: Int = 200,
        _ value: @escaping @MainActor () async -> Bool
    ) async -> Bool {
        for _ in 0..<attempts {
            if await value() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return await value()
    }
}

private actor DraftLifetimeRepository: MessagingRepositoryProtocol {
    enum Behavior: Sendable {
        case prepareFailure(NexusError)
        case terminalFailure
        case retryableFailure
        case suspendedPrepare
    }

    private let behavior: Behavior
    private(set) var prepareCount = 0
    private(set) var submissionCount = 0

    init(behavior: Behavior) { self.behavior = behavior }

    func bootstrap(limit: Int) async throws -> MessagingBootstrap {
        _ = limit
        return MessagingBootstrap(messages: [])
    }

    func refresh(before: PageCursor?, limit: Int) async throws
        -> MessagingSnapshot
    {
        _ = before
        _ = limit
        return MessagingSnapshot(messages: [], nextCursor: nil)
    }

    func enqueueText(_ text: String) async throws -> Message {
        _ = text
        throw NexusError.invariantViolation("unused")
    }

    func submit(_ message: Message) async -> MessageSubmissionResult {
        .rejected(message, reason: .invariantViolation("unused"))
    }

    func prepareAttachment(_ draft: MessagingAttachmentDraft) async throws
        -> Message
    {
        _ = draft
        prepareCount += 1
        switch behavior {
        case let .prepareFailure(error):
            throw error
        case .suspendedPrepare:
            try await Task.sleep(for: .seconds(30))
        case .terminalFailure, .retryableFailure:
            break
        }
        return Message(
            accountID: AccountID("account"),
            chatID: ChatID("chat"),
            clientMessageID: ClientMessageID(UUID().uuidString),
            senderID: UserID("me"),
            content: .media(caption: nil, attachments: []),
            createdAt: .now,
            deliveryState: .queued,
            isOutgoing: true
        )
    }

    func submitAttachment(
        _ message: Message,
        draft: MessagingAttachmentDraft
    ) async -> MessageSubmissionResult {
        _ = draft
        submissionCount += 1
        var failed = message
        switch behavior {
        case .retryableFailure:
            failed.deliveryState = .queued
            return .queued(failed, reason: .transport)
        case .prepareFailure, .terminalFailure, .suspendedPrepare:
            failed.deliveryState = .failed
            return .rejected(failed, reason: .forbidden)
        }
    }

    func saveDraft(_ value: String) async throws { _ = value }
}
