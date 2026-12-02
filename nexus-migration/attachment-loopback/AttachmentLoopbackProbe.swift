import Foundation
import NexusCore
import NexusDomain
import NexusMessaging
import NexusNetworking
import NexusPersistence
import NexusSecurity

private struct CheckFailed: Error { let message: String }
private func check(_ value: Bool, _ message: String) throws {
    guard value else { throw CheckFailed(message: message) }
}

@main
struct AttachmentLoopbackProbe {
    static func main() async {
        do { try await run() }
        catch {
            // HTTP and credential objects can carry private values. Only fixture check labels are reported.
            print("FAIL " + ((error as? CheckFailed)?.message ?? "client operation failed"))
            exit(1)
        }
    }

    private static func run() async throws {
        let args = CommandLine.arguments
        guard args.count == 5, let port = UInt16(args[1]), port > 0,
              ["enqueue", "recover"].contains(args[2]),
              ["message_unknown", "upload_unknown"].contains(args[3]),
              let token = ProcessInfo.processInfo.environment["NEXUS_ATTACHMENT_LOOPBACK_TOKEN"], !token.isEmpty
        else { throw CheckFailed(message: "arguments") }
        let root = URL(fileURLWithPath: args[4], isDirectory: true)
        let source = root.appendingPathComponent("source.jpg")
        let expectedBytesURL = args[2] == "enqueue" ? source : root.appendingPathComponent("expected-bytes")
        let bytes = try Data(contentsOf: expectedBytesURL)
        if args[2] == "recover" {
            try check(!FileManager.default.fileExists(atPath: source.path), "picker source still available")
        }
        let caption = "Проверка вложения · café"
        let context = MessagingContext(accountID: AccountID("10000000-0000-4000-8000-000000000001"),
                                       chatID: ChatID("20000000-0000-4000-8000-000000000002"),
                                       currentUserID: UserID("30000000-0000-4000-8000-000000000003"), chatKind: .personal)
        let base = URL(string: "http://127.0.0.1:\(port)/api")!
        let environment = try AppEnvironment(restBaseURL: base, realtimeURL: base, callSignalingURL: base, isProduction: false)
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.connectionProxyDictionary = [:]
        config.timeoutIntervalForRequest = 6
        config.timeoutIntervalForResource = 10
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let credential = TokenPair(accessToken: token, refreshToken: UUID().uuidString)
        let vault = InMemoryCredentialVault(tokens: [context.accountID: credential], activeAccountID: context.accountID)
        let client = LiveAPIClient(environment: environment, session: session, vault: vault)
        let store = try NexusDatabase(path: root.appendingPathComponent("messages.sqlite").path)
        let repo = MessagingRepository(context: context, remote: LiveMessagingRemoteAPI(client: client),
                                       cache: store, drafts: store)
        let message: Message
        let draft: MessagingAttachmentDraft
        if args[2] == "enqueue" {
            draft = .file(.init(kind: .photo, localFileURL: source, mimeType: "image/jpeg", fileName: "proof.jpg",
                                caption: caption, width: 320, height: 200))
            message = try await repo.prepareAttachment(draft)
            try await store.saveDraft("newer unrelated draft", accountID: context.accountID, chatID: context.chatID)
        } else {
            // This program is invoked a second time. No client, repository, credential vault
            // or URLSession object from enqueue is available to this process.
            let restored = try await repo.recoverOutbox(dueAt: .distantFuture, limit: 10)
            guard restored.messages.count == 1, let pending = restored.messages.first,
                  let owned = restored.pendingAttachmentDrafts[pending.clientMessageID]
            else { throw CheckFailed(message: "restart did not recover the owned outbox row") }
            message = pending
            draft = owned
        }
        let rows = try await store.ordinaryAttachments(accountID: context.accountID, chatID: context.chatID)
        guard rows.count == 1, let row = rows.first, row.clientMessageID == message.clientMessageID else {
            throw CheckFailed(message: "original staged identity")
        }
        try check(try Data(contentsOf: row.fileURL) == bytes && draft.caption == caption, "original caption or bytes")
        let result = await repo.submitAttachment(message, draft: draft)
        let remaining = try await store.ordinaryAttachments(accountID: context.accountID, chatID: context.chatID)
        if args[2] == "recover", args[3] == "message_unknown" {
            guard case let .accepted(accepted) = result, accepted.messageID?.rawValue == "40000000-0000-4000-8000-000000000004",
                  accepted.clientMessageID == message.clientMessageID,
                  case let .media(text, attachments) = accepted.content,
                  text == caption, attachments.count == 1, let media = attachments.first,
                  media.byteCount == Int64(bytes.count), media.fileName == "proof.jpg" else {
                throw CheckFailed(message: "missing canonical recovered projection")
            }
            let saved = try await store.messages(accountID: context.accountID, chatID: context.chatID,
                                                 beforeSequence: nil, limit: 10)
            try check(saved == [accepted], "canonical SQLite history")
            try check(remaining.isEmpty && !FileManager.default.fileExists(atPath: row.fileURL.path), "confirmed row cleanup")
        } else {
            guard case .queued = result else { throw CheckFailed(message: "lost reply did not leave a pending row") }
            try check(remaining.count == 1 && remaining.first?.fileURL == row.fileURL, "lost staged owner")
            let decision = try await store.restAttachmentDispatch(message, record: row).inspect()
            let expected = args[3] == "upload_unknown" ? "upload_uncertain" : "message_uncertain"
            try check(decision.phase == expected, "persisted attempt phase")
            try check(try Data(contentsOf: row.fileURL) == bytes, "queued bytes changed")
        }
        try check(try await store.draft(accountID: context.accountID, chatID: context.chatID) == "newer unrelated draft",
                  "newer draft changed")
        print("PASS \(args[2]) \(args[3]) \(message.clientMessageID.rawValue)")
    }
}
