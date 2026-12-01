import CryptoKit
import Darwin
import Foundation
import NexusCore
import NexusDomain
import NexusRustC

public struct RESTAttachmentDecision: Sendable {
    public let phase: String
    public let attempt: UInt64
    public let url: String?
    public let server: String?
    public let resourceSHA256: String
}

/// Grants effects only after the current database owner commits the Rust transition.
public struct RESTAttachmentDispatchSession: Sendable {
    let database: NexusDatabase
    public let record: OrdinaryAttachmentOutboxRecord
    let original: Message
    let intent: RESTAttachmentDispatch.Intent

    public func matches(accountID: AccountID, chatID: ChatID, senderID: UserID, clientMessageID: ClientMessageID) -> Bool {
        original.accountID.rawValue.utf8.elementsEqual(accountID.rawValue.utf8)
            && original.chatID.rawValue.utf8.elementsEqual(chatID.rawValue.utf8)
            && original.senderID.rawValue.utf8.elementsEqual(senderID.rawValue.utf8)
            && original.clientMessageID.rawValue.utf8.elementsEqual(clientMessageID.rawValue.utf8)
    }

    private func apply(_ action: RESTAttachmentDispatch.Action) async throws -> RESTAttachmentDispatch.Result {
        try await database.advanceRESTAttachment(self, action: action)
    }

    public func inspect() async throws -> RESTAttachmentDecision {
        try await apply(.init("inspect")).decision(for: intent)
    }

    public func claimUpload(_ attempt: UInt64) async throws -> Bool {
        try await apply(.init("claim_upload", attempt: attempt)).effect == "upload"
    }

    public func uploaded(_ attempt: UInt64, url: String) async throws -> RESTAttachmentDecision {
        try await apply(.init("uploaded", attempt: attempt, url: url)).decision(for: intent)
    }

    public func claimMessage(_ attempt: UInt64) async throws -> Bool {
        try await apply(.init("claim_message", attempt: attempt)).effect == "post_message"
    }

    public func refused(_ attempt: UInt64, upload: Bool, status: Int) async throws {
        _ = try await apply(.init(upload ? "upload_refused" : "message_refused", attempt: attempt, status: status))
    }

    public func reconcile(_ attempt: UInt64) async throws -> Bool {
        try await apply(.init("reconcile", attempt: attempt)).effect == "lookup_message"
    }

    public func confirmed(_ attempt: UInt64, server: String) async throws {
        let result = try await apply(.init("confirmed", attempt: attempt, server: server))
        guard result.phase == "accepted", result.server == server else { throw NexusError.storage }
    }
}

enum RESTAttachmentDispatch {
    struct Intent: Encodable, Sendable {
        let account: String
        let chat: String
        let sender: String
        let client: String
        let resource_sha256: String
        let metadata_sha256: String

        init(_ message: Message, resource: String, payload: Data) {
            account = message.accountID.rawValue
            chat = message.chatID.rawValue
            sender = message.senderID.rawValue
            client = message.clientMessageID.rawValue
            resource_sha256 = resource
            metadata_sha256 = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        }
    }

    struct Action: Encodable, Sendable {
        let kind: String
        let attempt: UInt64?
        let url: String?
        let server: String?
        let status: Int?

        init(_ kind: String, attempt: UInt64? = nil, url: String? = nil, server: String? = nil, status: Int? = nil) {
            self.kind = kind
            self.attempt = attempt
            self.url = url
            self.server = server
            self.status = status
        }
    }

    struct Result: Decodable, Sendable {
        let state: String
        let token: String
        let phase: String
        let attempt: UInt64
        let effect: String
        let server: String?
        let url: String?

        func decision(for intent: Intent) -> RESTAttachmentDecision {
            .init(phase: phase, attempt: attempt, url: url, server: server, resourceSHA256: intent.resource_sha256)
        }
    }

    private struct Input: Encodable {
        let version = 1
        let command: Command
    }
    private struct Command: Encodable {
        let op = "rest_attachment_dispatch"
        let intent: Intent
        let previous: String?
        let token: String
        let action: Action
    }
    private struct Output: Decodable {
        let version: Int
        let ok: Bool
        let result: Result?
    }

    static func transition(_ intent: Intent, token: String, previous: String?, action: Action) throws -> Result {
        guard (previous?.utf8.count ?? 0) <= 16 * 1024, (action.url?.utf8.count ?? 0) <= 4096,
              (action.server?.utf8.count ?? 0) <= 512 else { throw NexusError.storage }
        let input = Input(command: .init(intent: intent, previous: previous, token: token, action: action))
        let bytes = try JSONEncoder().encode(input)
        guard bytes.count <= 64 * 1024 else { throw NexusError.storage }
        let handle = bytes.withUnsafeBytes { nexus_bridge_call($0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
        guard handle != 0 else { throw NexusError.storage }
        defer { _ = nexus_bridge_response_release(handle) }
        let size = nexus_bridge_response_size(handle)
        guard size > 0, size <= 32 * 1024 else { throw NexusError.storage }
        var data = Data(count: size)
        let copied = data.withUnsafeMutableBytes {
            nexus_bridge_response_copy(handle, $0.bindMemory(to: UInt8.self).baseAddress, $0.count)
        }
        guard copied == 0 else { throw NexusError.storage }
        let output = try JSONDecoder().decode(Output.self, from: data)
        guard output.version == 1, output.ok, let result = output.result, result.token == token,
              result.state.utf8.count <= 16 * 1024 else { throw NexusError.storage }
        return result
    }

    static func resourceDigest(_ file: URL, count: Int64) throws -> String {
        guard file.isFileURL, count > 0, count <= 100 * 1024 * 1024 else { throw NexusError.storage }
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw NexusError.storage }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size == count else { throw NexusError.storage }
        var sha = SHA256()
        var read: Int64 = 0
        while let chunk = try handle.read(upToCount: 256 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            read += Int64(chunk.count)
            guard read <= count else { throw NexusError.storage }
            sha.update(data: chunk)
        }
        guard read == count else { throw NexusError.storage }
        return sha.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
