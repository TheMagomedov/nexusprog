import Foundation
import CryptoKit
import Security

public enum NexusPendingVaultError: Error, Sendable, Equatable {
    case invalidInput, corrupt, unavailableBeforeWrite, exclusionUnavailableBeforeWrite
    case revisionConflict, staleWriter, cancellationPending, settlementRequired, terminalFlow
    case writeOutcomeUnknown
}

/// Persistent flow identity, never a provisional account UUID. Construction does
/// not create randomness: the platform supplies the original CSPRNG flow ID.
public struct NexusPendingVaultScope: Codable, Sendable, Equatable {
    public static let server = "https://api.nexus-corp.ru/api"
    public static let contract = "nexus-native-backend-delta/1"
    public static let namespace = "chat.nexus.pending-auth.v1"
    public let flowID: Data
    public init(flowID: Data) throws {
        guard flowID.count == 16, flowID.contains(where: { $0 != 0 }) else { throw NexusPendingVaultError.invalidInput }
        self.flowID = flowID
    }
    fileprivate var key: String {
        // Prefix also prevents accidental use with the account-only backing,
        // which accepts exactly 64 hex characters and a different fixed service.
        "pending-auth-v1:" + pendingDigest(Data((Self.namespace + "\0" + Self.server + "\0" + Self.contract + "\0").utf8) + flowID)
    }
    fileprivate func validate() throws { _ = try Self(flowID: flowID) }
}

public struct NexusPendingWriter: Codable, Sendable, Equatable {
    public let owner: Data
    public let generation: UInt64
    public let writeSequence: UInt64
    public init(owner: Data, generation: UInt64, writeSequence: UInt64) throws {
        guard owner.count == 32, owner.contains(where: { $0 != 0 }), writeSequence > 0 else { throw NexusPendingVaultError.invalidInput }
        self.owner = owner; self.generation = generation; self.writeSequence = writeSequence
    }
    fileprivate func validate() throws { _ = try Self(owner: owner, generation: generation, writeSequence: writeSequence) }
    fileprivate func succeeds(_ old: Self) -> Bool {
        generation > old.generation || (generation == old.generation && owner == old.owner && writeSequence > old.writeSequence)
    }
}

/// Only the own Rust PersistPending effect supplies this descriptor. The bool is
/// derived from Rust's Cancelled state; Swift metadata is not auth/cancel proof.
public struct NexusPendingVaultWrite: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let scope: NexusPendingVaultScope
    public let expectedRevision: UInt64
    public let revision: UInt64
    public let writer: NexusPendingWriter
    public let writeID: String
    public let terminalCancelled: Bool
    public let bytes: Data
    public init(scope: NexusPendingVaultScope, expectedRevision: UInt64, revision: UInt64,
                writer: NexusPendingWriter, writeID: String, terminalCancelled: Bool, bytes: Data) throws {
        try scope.validate(); try writer.validate()
        guard expectedRevision < UInt64.max, revision == expectedRevision + 1,
              pendingIdentity(writeID), !bytes.isEmpty, bytes.count <= 128 * 1024 else { throw NexusPendingVaultError.invalidInput }
        self.scope = scope; self.expectedRevision = expectedRevision; self.revision = revision
        self.writer = writer; self.writeID = writeID; self.terminalCancelled = terminalCancelled; self.bytes = bytes
    }
    public var description: String { "NexusPendingVaultWrite([REDACTED])" }
    public var debugDescription: String { description }
}

public struct NexusPendingVaultRecord: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let revision: UInt64
    public let writer: NexusPendingWriter
    public let writeID: String
    public let terminalCancelled: Bool
    public let bytes: Data
    public var description: String { "NexusPendingVaultRecord([REDACTED])" }
    public var debugDescription: String { description }
}
public struct NexusPendingCancellationIntent: Codable, Sendable, Equatable {
    public let id: UUID
    public let settlingWriteID: String?
}
public enum NexusPendingVaultLoad: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    case missing
    case record(NexusPendingVaultRecord)
    case cancellationRecovery(NexusPendingCancellationIntent, NexusPendingVaultRecord?, NexusPendingVaultWrite?)
    public var description: String { "NexusPendingVaultLoad([REDACTED])" }
    public var debugDescription: String { description }
}
public struct NexusPendingVaultReceipt: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let record: NexusPendingVaultRecord
    public let cancellationIntent: NexusPendingCancellationIntent?
    public var description: String { "NexusPendingVaultReceipt([REDACTED])" }
    public var debugDescription: String { description }
}

private struct PendingStored: Codable, Equatable {
    let revision: UInt64
    let writer: NexusPendingWriter
    let writeID: String
    let terminalCancelled: Bool
    let bytes: Data
    let payloadSHA256: String
    init(_ write: NexusPendingVaultWrite) {
        revision = write.revision; writer = write.writer; writeID = write.writeID
        terminalCancelled = write.terminalCancelled; bytes = write.bytes; payloadSHA256 = pendingDigest(bytes)
    }
    func validate() throws {
        try writer.validate()
        guard revision > 0, pendingIdentity(writeID), !bytes.isEmpty, bytes.count <= 128 * 1024,
              payloadSHA256 == pendingDigest(bytes) else { throw NexusPendingVaultError.corrupt }
    }
    var record: NexusPendingVaultRecord { NexusPendingVaultRecord(revision: revision, writer: writer, writeID: writeID, terminalCancelled: terminalCancelled, bytes: bytes) }
    func write(scope: NexusPendingVaultScope) throws -> NexusPendingVaultWrite {
        try NexusPendingVaultWrite(scope: scope, expectedRevision: revision - 1, revision: revision, writer: writer,
                                   writeID: writeID, terminalCancelled: terminalCancelled, bytes: bytes)
    }
}
private struct PendingEnvelope: Codable, Equatable {
    let version: Int
    let namespace: String
    let server: String
    let contract: String
    let scope: NexusPendingVaultScope
    var current: PendingStored?
    var cancellation: NexusPendingCancellationIntent?
    var settling: PendingStored?
    var completedCancellationID: UUID?
    init(scope: NexusPendingVaultScope) {
        version = 1; namespace = NexusPendingVaultScope.namespace; server = NexusPendingVaultScope.server
        contract = NexusPendingVaultScope.contract; self.scope = scope
    }
    func validate(scope expected: NexusPendingVaultScope) throws {
        try scope.validate()
        guard version == 1, namespace == NexusPendingVaultScope.namespace,
              server == NexusPendingVaultScope.server, contract == NexusPendingVaultScope.contract,
              scope == expected, current != nil || settling != nil,
              settling?.writeID == cancellation?.settlingWriteID else { throw NexusPendingVaultError.corrupt }
        try current?.validate(); try settling?.validate()
        if completedCancellationID != nil {
            guard current?.terminalCancelled == true, cancellation == nil, settling == nil else { throw NexusPendingVaultError.corrupt }
        }
        if cancellation != nil && completedCancellationID != nil { throw NexusPendingVaultError.corrupt }
        if let id = cancellation?.settlingWriteID, !pendingIdentity(id) { throw NexusPendingVaultError.corrupt }
        if let settling {
            guard cancellation != nil, !settling.terminalCancelled else { throw NexusPendingVaultError.corrupt }
            // Candidate may be pending, already committed, or retained below a
            // later terminal tombstone. No unrelated ordinary state is valid.
            if let current {
                guard current == settling ||
                    (!current.terminalCancelled && current.revision < UInt64.max && settling.revision == current.revision + 1 && settling.writer.succeeds(current.writer)) ||
                    (current.terminalCancelled && settling.revision < UInt64.max && current.revision == settling.revision + 1 && current.writer.succeeds(settling.writer)) else { throw NexusPendingVaultError.corrupt }
            } else { guard settling.revision == 1 else { throw NexusPendingVaultError.corrupt } }
        }
    }
}
private enum PendingOperation: Equatable {
    case commit(PendingStored)
    case initialCancellation(UUID, PendingStored)
    case cancel(UUID, PendingStored?)
    case finish(UUID, String)
}
private struct PendingUncertain {
    let operation: PendingOperation
    let before: PendingEnvelope?
    let next: PendingEnvelope
}

/// Uses the existing backing and cross-process exclusion interfaces. All mutable
/// executor state is accessed within that exclusion. No await/network occurs in
/// the critical section. All cooperating writers must share the same lock.
/// A receipt is ONLY actual opaque readback; Rust alone releases HTTP/UI.
public final class NexusPendingAuthVault: @unchecked Sendable {
    private let backing: any NexusVaultBacking
    private let exclusion: any NexusVaultExclusion
    private var uncertain: [String: PendingUncertain] = [:]
    public init(backing: any NexusVaultBacking, exclusion: any NexusVaultExclusion) {
        self.backing = backing; self.exclusion = exclusion
    }
    public func load(_ scope: NexusPendingVaultScope) throws -> NexusPendingVaultLoad {
        try serial {
            try scope.validate()
            guard uncertain[scope.key] == nil else { throw NexusPendingVaultError.writeOutcomeUnknown }
            return try classify(read(scope), scope: scope)
        }
    }
    /// Resolves only the exact envelope already attempted. A different/older
    /// readback does not clear the latch or authorize ordinary operations.
    public func reconcile(_ scope: NexusPendingVaultScope) throws -> NexusPendingVaultLoad {
        try serial {
            try scope.validate()
            guard let attempt = uncertain[scope.key] else { return try classify(read(scope), scope: scope) }
            guard let actual = try? read(scope), actual == attempt.next else { throw NexusPendingVaultError.writeOutcomeUnknown }
            uncertain.removeValue(forKey: scope.key)
            return try classify(actual, scope: scope)
        }
    }
    public func commit(_ write: NexusPendingVaultWrite) throws -> NexusPendingVaultReceipt {
        try serial {
            let desired = PendingStored(write); let operation = PendingOperation.commit(desired)
            if let actual = try retry(scope: write.scope, operation: operation) { return try receipt(actual) }
            let current = try read(write.scope)
            if let current, current.current == desired { return try receipt(current) }
            guard (current?.current?.revision ?? 0) == write.expectedRevision else { throw NexusPendingVaultError.revisionConflict }
            if let old = current?.current {
                guard !old.terminalCancelled else { throw NexusPendingVaultError.terminalFlow }
                guard write.writer.succeeds(old.writer) else { throw NexusPendingVaultError.staleWriter }
            }
            if let intent = current?.cancellation {
                if write.terminalCancelled {
                    if let settling = current?.settling {
                        guard current?.current == settling else { throw NexusPendingVaultError.settlementRequired }
                    }
                } else {
                    guard intent.settlingWriteID == write.writeID, current?.settling == desired else { throw NexusPendingVaultError.cancellationPending }
                }
            } else if write.terminalCancelled { throw NexusPendingVaultError.settlementRequired }
            var next = current ?? PendingEnvelope(scope: write.scope); next.current = desired
            return try receipt(persist(next, before: current, scope: write.scope, operation: operation))
        }
    }
    /// Atomic bootstrap only for an otherwise empty flow and its own Rust-issued
    /// initial Cancelled write. No invented safe state or ordinary credential is
    /// inserted. Exact readback still requires the Rust ACK before terminal UI.
    public func beginEmptyCancellation(intentID: UUID, cancelledWrite: NexusPendingVaultWrite) throws -> NexusPendingVaultReceipt {
        guard cancelledWrite.expectedRevision == 0, cancelledWrite.revision == 1,
              cancelledWrite.terminalCancelled else { throw NexusPendingVaultError.invalidInput }
        return try serial {
            let desired = PendingStored(cancelledWrite)
            let operation = PendingOperation.initialCancellation(intentID, desired)
            if let actual = try retry(scope: cancelledWrite.scope, operation: operation) { return try receipt(actual) }
            let current = try read(cancelledWrite.scope)
            if let current {
                guard current.current == desired, current.settling == nil,
                      current.cancellation?.id == intentID || current.completedCancellationID == intentID else { throw NexusPendingVaultError.revisionConflict }
                return try receipt(current)
            }
            var next = PendingEnvelope(scope: cancelledWrite.scope)
            next.current = desired
            next.cancellation = NexusPendingCancellationIntent(id: intentID, settlingWriteID: nil)
            return try receipt(persist(next, before: nil, scope: cancelledWrite.scope, operation: operation))
        }
    }

    /// Must complete before acknowledging cancel intent to the presentation.
    /// If an issued Rust write exists, retain its complete opaque candidate so a
    /// restart can settle it without replaying its HTTP mutation.
    public func beginCancellation(_ scope: NexusPendingVaultScope, intentID: UUID,
                                  settlingWrite: NexusPendingVaultWrite? = nil) throws -> NexusPendingCancellationIntent {
        try scope.validate()
        guard settlingWrite == nil || settlingWrite?.scope == scope else { throw NexusPendingVaultError.invalidInput }
        if settlingWrite?.terminalCancelled == true { throw NexusPendingVaultError.invalidInput }
        return try serial {
            let settling = settlingWrite.map(PendingStored.init)
            let operation = PendingOperation.cancel(intentID, settling)
            if let actual = try retry(scope: scope, operation: operation) {
                guard let intent = actual.cancellation else { throw NexusPendingVaultError.corrupt }; return intent
            }
            let current = try read(scope)
            if let intent = current?.cancellation {
                guard intent.id == intentID, current?.settling == settling else { throw NexusPendingVaultError.revisionConflict }
                return intent
            }
            guard current?.current != nil || settling != nil else { throw NexusPendingVaultError.settlementRequired }
            if current?.current?.terminalCancelled == true { throw NexusPendingVaultError.terminalFlow }
            if let settling {
                let old = current?.current
                guard old == settling || ((old?.revision ?? 0) < UInt64.max && settling.revision == (old?.revision ?? 0) + 1) else { throw NexusPendingVaultError.revisionConflict }
                if let old, old != settling { guard settling.writer.succeeds(old.writer) else { throw NexusPendingVaultError.staleWriter } }
            }
            var next = current ?? PendingEnvelope(scope: scope)
            next.cancellation = NexusPendingCancellationIntent(id: intentID, settlingWriteID: settling?.writeID)
            next.settling = settling
            let actual = try persist(next, before: current, scope: scope, operation: operation)
            guard let intent = actual.cancellation else { throw NexusPendingVaultError.corrupt }; return intent
        }
    }
    /// Driver calls only AFTER Rust consumed the exact tombstone readback and
    /// produced terminal Cancelled. Metadata alone is not permission to finish.
    public func finishCancellation(_ scope: NexusPendingVaultScope, intentID: UUID, cancelledWriteID: String) throws {
        try serial {
            try scope.validate(); guard pendingIdentity(cancelledWriteID) else { throw NexusPendingVaultError.invalidInput }
            let operation = PendingOperation.finish(intentID, cancelledWriteID)
            if try retry(scope: scope, operation: operation) != nil { return }
            guard var current = try read(scope), let record = current.current,
                  record.terminalCancelled, record.writeID == cancelledWriteID else { throw NexusPendingVaultError.settlementRequired }
            if current.cancellation == nil {
                guard current.completedCancellationID == intentID else { throw NexusPendingVaultError.revisionConflict }
                return
            }
            guard current.cancellation?.id == intentID else { throw NexusPendingVaultError.revisionConflict }
            let before = current; current.cancellation = nil; current.settling = nil; current.completedCancellationID = intentID
            _ = try persist(current, before: before, scope: scope, operation: operation)
        }
    }
    private func serial<T>(_ body: () throws -> T) throws -> T {
        do { return try exclusion.withExclusive(body) }
        catch let error as NexusPendingVaultError { throw error }
        catch { throw NexusPendingVaultError.exclusionUnavailableBeforeWrite }
    }
    private func classify(_ envelope: PendingEnvelope?, scope: NexusPendingVaultScope) throws -> NexusPendingVaultLoad {
        guard let envelope else { return .missing }
        if let intent = envelope.cancellation {
            return .cancellationRecovery(intent, envelope.current?.record, try envelope.settling?.write(scope: scope))
        }
        guard let current = envelope.current else { throw NexusPendingVaultError.corrupt }
        return .record(current.record)
    }
    private func receipt(_ envelope: PendingEnvelope) throws -> NexusPendingVaultReceipt {
        guard let current = envelope.current else { throw NexusPendingVaultError.corrupt }
        return NexusPendingVaultReceipt(record: current.record, cancellationIntent: envelope.cancellation)
    }
    private func read(_ scope: NexusPendingVaultScope) throws -> PendingEnvelope? {
        let bytes: Data?
        do { bytes = try backing.read(key: scope.key) }
        catch { throw NexusPendingVaultError.unavailableBeforeWrite }
        guard let bytes else { return nil }
        guard !bytes.isEmpty, bytes.count <= pendingEnvelopeLimit else { throw NexusPendingVaultError.corrupt }
        do {
            let value = try JSONDecoder().decode(PendingEnvelope.self, from: bytes)
            try value.validate(scope: scope)
            guard try pendingEncode(value) == bytes else { throw NexusPendingVaultError.corrupt }
            return value
        } catch { throw NexusPendingVaultError.corrupt }
    }
    private func retry(scope: NexusPendingVaultScope, operation: PendingOperation) throws -> PendingEnvelope? {
        guard let attempt = uncertain[scope.key] else { return nil }
        guard attempt.operation == operation else { throw NexusPendingVaultError.writeOutcomeUnknown }
        let actual: PendingEnvelope?
        do { actual = try read(scope) } catch { throw NexusPendingVaultError.writeOutcomeUnknown }
        if actual == attempt.next { uncertain.removeValue(forKey: scope.key); return actual }
        guard actual == attempt.before else { throw NexusPendingVaultError.writeOutcomeUnknown }
        return try persist(attempt.next, before: actual, scope: scope, operation: operation)
    }
    private func persist(_ next: PendingEnvelope, before: PendingEnvelope?, scope: NexusPendingVaultScope,
                         operation: PendingOperation) throws -> PendingEnvelope {
        try next.validate(scope: scope)
        let bytes = try pendingEncode(next) // Bounds established before any store call.
        uncertain[scope.key] = PendingUncertain(operation: operation, before: before, next: next)
        do { try backing.store(key: scope.key, bytes: bytes, replacing: before != nil) }
        catch {
            if let actual = try? read(scope), actual == next { uncertain.removeValue(forKey: scope.key); return actual }
            throw NexusPendingVaultError.writeOutcomeUnknown
        }
        do {
            guard let actual = try read(scope), actual == next else { throw NexusPendingVaultError.writeOutcomeUnknown }
            uncertain.removeValue(forKey: scope.key); return actual
        } catch { throw NexusPendingVaultError.writeOutcomeUnknown }
    }
}

// Two maximum opaque payloads plus base64 expansion and bounded metadata.
private let pendingEnvelopeLimit = 384 * 1024
private func pendingEncode(_ value: PendingEnvelope) throws -> Data {
    let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    let data = try encoder.encode(value)
    guard data.count <= pendingEnvelopeLimit else { throw NexusPendingVaultError.invalidInput }
    return data
}
private func pendingIdentity(_ value: String) -> Bool {
    value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
}
private func pendingDigest(_ value: Data) -> String { SHA256.hash(data: value).map { String(format: "%02x", $0) }.joined() }

/// Optional future production backing. Construction is inert. Tests never call
/// this backing; it cannot query or purge the account/legacy service.
public final class NexusPendingKeychainBacking: NexusVaultBacking, @unchecked Sendable {
    public static let service = "chat.nexus.rust-pending-auth.v1"
    private let accessGroup: String
    public init(accessGroup: String) throws {
        guard !accessGroup.isEmpty, accessGroup.utf8.count <= 255,
              accessGroup.utf8.allSatisfy({ (0x21...0x7e).contains($0) && $0 != 0x2a }) else { throw NexusPendingVaultError.invalidInput }
        self.accessGroup = accessGroup
    }
    private func query(_ key: String) throws -> [String: Any] {
        guard key.hasPrefix("pending-auth-v1:"), pendingIdentity(String(key.dropFirst(16))) else { throw NexusPendingVaultError.invalidInput }
        var result: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service, kSecAttrAccount as String: key,
            kSecAttrAccessGroup as String: accessGroup, kSecAttrSynchronizable as String: false]
        #if os(macOS)
        result[kSecUseDataProtectionKeychain as String] = true
        #endif
        return result
    }
    public func read(key: String) throws -> Data? {
        var request = try query(key); request[kSecReturnData as String] = true; request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?; let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = result as? Data else { throw NexusPendingVaultError.unavailableBeforeWrite }
        return bytes
    }
    public func store(key: String, bytes: Data, replacing: Bool) throws {
        guard !bytes.isEmpty, bytes.count <= pendingEnvelopeLimit else { throw NexusPendingVaultError.invalidInput }
        let query = try query(key)
        var attributes: [String: Any] = [kSecValueData as String: bytes, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let status: OSStatus
        if replacing { status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary) }
        else { attributes.merge(query) { _, next in next }; status = SecItemAdd(attributes as CFDictionary, nil) }
        guard status == errSecSuccess else { throw NexusPendingVaultError.writeOutcomeUnknown }
    }
}
