import Foundation

public enum NexusPendingWireError: Error, Sendable {
    case oversized, invalidReply, bindingMismatch
}

extension NexusPendingVaultWrite {
    /// Decodes only an own Rust persistence effect, bound to the caller's flow
    /// and generation. This is not commit/authentication proof: only Rust's exact
    /// readback ACK releases the held transition. Opaque bytes remain opaque.
    public init(replyJSON: Data, expectedScope: NexusPendingVaultScope,
                expectedGeneration: UInt64, ownerContext: NexusAuthOwnerContext) throws {
        guard ownerContext == .durableFlow else { throw NexusPendingWireError.bindingMismatch }
        guard !replyJSON.isEmpty, replyJSON.count <= 2 * 1024 * 1024 else { throw NexusPendingWireError.oversized }
        let wire: PendingWireEnvelope
        do {
            var scanner = PendingWireScanner(bytes: Array(replyJSON))
            try scanner.validate()
            wire = try JSONDecoder().decode(PendingWireEnvelope.self, from: replyJSON)
        } catch { throw NexusPendingWireError.invalidReply }
        let value = wire.write
        guard value.scope == expectedScope, value.writer.generation == expectedGeneration else {
            throw NexusPendingWireError.bindingMismatch
        }
        self = value
    }
}

private struct PendingWireKey: CodingKey {
    let stringValue: String
    let intValue: Int? = nil
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
    static func key(_ name: String) -> Self { Self(stringValue: name)! }
}
private func pendingWireExact(_ fields: KeyedDecodingContainer<PendingWireKey>, _ expected: Set<String>) throws {
    guard Set(fields.allKeys.map(\.stringValue)) == expected else { throw NexusPendingWireError.invalidReply }
}
private struct PendingWriteWire: Decodable {
    let value: NexusPendingVaultWrite
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: PendingWireKey.self)
        try pendingWireExact(fields, ["server", "contract", "namespace", "flow_id", "expected_revision", "revision", "writer", "write_id", "terminal_cancelled", "bytes"])
        guard try fields.decode(String.self, forKey: .key("server")) == NexusPendingVaultScope.server,
              try fields.decode(String.self, forKey: .key("contract")) == NexusPendingVaultScope.contract,
              try fields.decode(String.self, forKey: .key("namespace")) == NexusPendingVaultScope.namespace else { throw NexusPendingWireError.invalidReply }
        let scope = try NexusPendingVaultScope(flowID: Data(fields.decode([UInt8].self, forKey: .key("flow_id"))))
        let writerFields = try fields.nestedContainer(keyedBy: PendingWireKey.self, forKey: .key("writer"))
        try pendingWireExact(writerFields, ["owner", "generation", "write_sequence"])
        let writer = try NexusPendingWriter(owner: Data(writerFields.decode([UInt8].self, forKey: .key("owner"))),
            generation: writerFields.decode(UInt64.self, forKey: .key("generation")),
            writeSequence: writerFields.decode(UInt64.self, forKey: .key("write_sequence")))
        value = try NexusPendingVaultWrite(scope: scope,
            expectedRevision: fields.decode(UInt64.self, forKey: .key("expected_revision")),
            revision: fields.decode(UInt64.self, forKey: .key("revision")), writer: writer,
            writeID: fields.decode(String.self, forKey: .key("write_id")),
            terminalCancelled: fields.decode(Bool.self, forKey: .key("terminal_cancelled")),
            bytes: Data(fields.decode([UInt8].self, forKey: .key("bytes"))))
    }
}
private struct PendingWireEnvelope: Decodable {
    let write: NexusPendingVaultWrite
    init(from decoder: Decoder) throws {
        let top = try decoder.container(keyedBy: PendingWireKey.self)
        try pendingWireExact(top, ["version", "ok", "result"])
        guard try top.decode(UInt8.self, forKey: .key("version")) == 1,
              try top.decode(Bool.self, forKey: .key("ok")) else { throw NexusPendingWireError.invalidReply }
        let result = try top.nestedContainer(keyedBy: PendingWireKey.self, forKey: .key("result"))
        let resultKeys: Set<String> = ["state", "effect", "failure"]
        try pendingWireExact(result, result.contains(.key("session")) ? resultKeys.union(["session"]) : resultKeys)
        if result.contains(.key("session")) {
            guard try result.decode(UInt64.self, forKey: .key("session")) > 0 else { throw NexusPendingWireError.invalidReply }
        }
        guard try result.decodeNil(forKey: .key("failure")) else { throw NexusPendingWireError.invalidReply }
        let state = try result.nestedContainer(keyedBy: PendingWireKey.self, forKey: .key("state"))
        try pendingWireExact(state, ["stage", "revision", "recovery_reason", "pending_write_failure"])
        let stage = try state.decode(String.self, forKey: .key("stage"))
        let revision = try state.decode(UInt64.self, forKey: .key("revision"))
        _ = try state.decodeIfPresent(String.self, forKey: .key("recovery_reason"))
        let failure = try state.decodeIfPresent(String.self, forKey: .key("pending_write_failure"))
        guard failure == nil || ["definitely_not_written", "outcome_unknown"].contains(failure!) else { throw NexusPendingWireError.invalidReply }
        let effect = try result.nestedContainer(keyedBy: PendingWireKey.self, forKey: .key("effect"))
        try pendingWireExact(effect, ["kind", "write"])
        let kind = try effect.decode(String.self, forKey: .key("kind"))
        guard ["persist_pending", "settlement_required", "pending_write"].contains(kind),
              ["awaiting_pending_write", "cancellation_settlement"].contains(stage),
              kind != "settlement_required" || stage == "cancellation_settlement" else { throw NexusPendingWireError.invalidReply }
        write = try effect.decode(PendingWriteWire.self, forKey: .key("write")).value
        guard write.expectedRevision == revision else { throw NexusPendingWireError.invalidReply }
    }
}

/// Bounds structural work and rejects duplicate/escaped-equivalent keys before
/// JSONDecoder can coalesce them. UInt64 is decoded directly, never via NSNumber.
private struct PendingWireScanner {
    let bytes: [UInt8]
    var offset = 0
    mutating func space() { while offset < bytes.count && [9,10,13,32].contains(bytes[offset]) { offset += 1 } }
    mutating func take(_ byte: UInt8) -> Bool {
        space(); guard offset < bytes.count, bytes[offset] == byte else { return false }
        offset += 1; return true
    }
    mutating func string() throws -> Data {
        space(); let start = offset
        guard take(34) else { throw NexusPendingWireError.invalidReply }
        while offset < bytes.count {
            let byte = bytes[offset]; offset += 1
            if byte == 34 { return Data(bytes[start..<offset]) }
            if byte == 92 {
                guard offset < bytes.count else { throw NexusPendingWireError.invalidReply }
                offset += 1
            } else if byte < 32 { throw NexusPendingWireError.invalidReply }
        }
        throw NexusPendingWireError.invalidReply
    }
    mutating func value(depth: Int) throws {
        space(); guard depth <= 12, offset < bytes.count else { throw NexusPendingWireError.invalidReply }
        switch bytes[offset] {
        case 123:
            offset += 1; var keys = Set<String>()
            if take(125) { return }
            repeat {
                let token = try string()
                guard let key = try? JSONDecoder().decode(String.self, from: token), keys.insert(key).inserted,
                      keys.count <= 32, take(58) else { throw NexusPendingWireError.invalidReply }
                try value(depth: depth + 1)
                if take(125) { return }
            } while take(44)
            throw NexusPendingWireError.invalidReply
        case 91:
            offset += 1; var count = 0
            if take(93) { return }
            repeat {
                count += 1; guard count <= 128 * 1024 else { throw NexusPendingWireError.invalidReply }
                try value(depth: depth + 1)
                if take(93) { return }
            } while take(44)
            throw NexusPendingWireError.invalidReply
        case 34: _ = try string()
        default:
            let start = offset
            while offset < bytes.count && ![9,10,13,32,44,93,125].contains(bytes[offset]) { offset += 1 }
            guard offset > start else { throw NexusPendingWireError.invalidReply }
            let token = bytes[start..<offset]
            if !["true", "false", "null"].contains(String(decoding: token, as: UTF8.self)) {
                guard token.count <= 20, token.allSatisfy({ (48...57).contains($0) }),
                      token.count == 1 || token.first != 48 else { throw NexusPendingWireError.invalidReply }
            }
        }
    }
    mutating func validate() throws {
        try value(depth: 0); space()
        guard offset == bytes.count else { throw NexusPendingWireError.invalidReply }
    }
}
