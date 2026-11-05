import Foundation
import Security
import CryptoKit
import Darwin

public enum NexusVaultError: Error, Sendable, Equatable {
    case invalidInput, malformedRecord, conflict, signOutPending, lockBusy
    case writeOutcomeUnknown
    case keychainFailure(Int32)
    case lockFailure(Int32)
}

public struct NexusVaultScope: Codable, Sendable, Equatable {
    public static let server = "https://api.nexus-corp.ru/api"
    public let accountID: String
    public init(accountID: String) throws {
        guard accountID.utf8.count == 36, let uuid = UUID(uuidString: accountID),
              uuid.uuidString.lowercased() == accountID.lowercased() else { throw NexusVaultError.invalidInput }
        self.accountID = uuid.uuidString.lowercased()
    }
    fileprivate var key: String { digest(Data((Self.server + "\0" + accountID).utf8)) }
}

public enum NexusVaultCredentialState: String, Codable, Sendable { case ready, rotationPending = "rotation_pending", revoked }

/// Values come from a Rust persist_vault effect. The bytes remain opaque here;
/// Rust must validate actual readback before publishing auth or releasing HTTP.
public struct NexusVaultWrite: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let scope: NexusVaultScope
    public let expectedRevision: UInt64
    public let revision: UInt64
    public let state: NexusVaultCredentialState
    public let writeID: String
    public let bytes: Data
    public init(scope: NexusVaultScope, expectedRevision: UInt64, revision: UInt64,
                state: NexusVaultCredentialState, writeID: String, bytes: Data) throws {
        guard expectedRevision < UInt64.max, revision == expectedRevision + 1,
              validIdentity(writeID), !bytes.isEmpty, bytes.count <= 128 * 1024 else { throw NexusVaultError.invalidInput }
        self.scope = scope; self.expectedRevision = expectedRevision; self.revision = revision
        self.state = state; self.writeID = writeID; self.bytes = bytes
    }
    public var description: String { "NexusVaultWrite([REDACTED])" }
    public var debugDescription: String { description }
}

public struct NexusVaultRecord: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let revision: UInt64
    public let state: NexusVaultCredentialState
    public let writeID: String
    public let bytes: Data
    public var description: String { "NexusVaultRecord([REDACTED])" }
    public var debugDescription: String { description }
}

public struct NexusSignOutIntent: Codable, Sendable, Equatable {
    public let id: UUID
    /// At most this already-issued Rust write may settle after the fence.
    public let settlingWriteID: String?
}

public enum NexusVaultLoad: Sendable {
    case empty
    case record(NexusVaultRecord)
    /// Never use this record for normal session restore or publish its access.
    /// Restore solely to complete Rust local revocation before opening the UI.
    case signOutRecovery(NexusSignOutIntent, NexusVaultRecord?, NexusVaultWrite?)
}

public struct NexusVaultReceipt: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let record: NexusVaultRecord
    public let signOutIntent: NexusSignOutIntent?
    public var description: String { "NexusVaultReceipt([REDACTED])" }
    public var debugDescription: String { description }
}

/// Backing methods run only under the shared exclusion. A write may succeed and
/// still throw/lose its reply: executor always verifies actual readback.
public protocol NexusVaultBacking: Sendable {
    func read(key: String) throws -> Data?
    func store(key: String, bytes: Data, replacing: Bool) throws
}

public protocol NexusVaultExclusion: Sendable {
    func withExclusive<T>(_ body: () throws -> T) throws -> T
}

private struct StoredCredential: Codable, Equatable {
    let revision: UInt64
    let state: NexusVaultCredentialState
    let writeID: String
    let bytes: Data
    let payloadSHA256: String
    init(_ write: NexusVaultWrite) {
        revision = write.revision; state = write.state; writeID = write.writeID
        bytes = write.bytes; payloadSHA256 = digest(write.bytes)
    }
    var publicRecord: NexusVaultRecord { NexusVaultRecord(revision: revision, state: state, writeID: writeID, bytes: bytes) }
    func validate() throws {
        guard revision > 0, validIdentity(writeID), !bytes.isEmpty, bytes.count <= 128 * 1024,
              payloadSHA256 == digest(bytes) else { throw NexusVaultError.malformedRecord }
    }
}

private struct VaultEnvelope: Codable, Equatable {
    let version: Int
    let server: String
    let accountID: String
    var credential: StoredCredential?
    var signOut: NexusSignOutIntent?
    var settlingCredential: StoredCredential?
    init(scope: NexusVaultScope) {
        version = 1; server = NexusVaultScope.server; accountID = scope.accountID
        credential = nil; signOut = nil; settlingCredential = nil
    }
    func validate(scope: NexusVaultScope) throws {
        guard version == 1, server == NexusVaultScope.server, accountID == scope.accountID,
              (credential != nil || signOut != nil),
              (credential != nil || settlingCredential != nil) else { throw NexusVaultError.malformedRecord }
        try credential?.validate()
        if let id = signOut?.settlingWriteID, !validIdentity(id) { throw NexusVaultError.malformedRecord }
        try settlingCredential?.validate()
        guard settlingCredential?.writeID == signOut?.settlingWriteID else { throw NexusVaultError.malformedRecord }
    }
}

/// Serial, cross-process CAS over a dedicated credential service. Invoke off the
/// main thread; no asynchronous suspension occurs while holding the exclusion.
/// Each cooperating app/extension must use the SAME backing and lock location.
/// No method reads, migrates or deletes the application's previous credentials.
public final class NexusAuthVault: @unchecked Sendable {
    private let backing: any NexusVaultBacking
    private let exclusion: any NexusVaultExclusion
    public init(backing: any NexusVaultBacking, exclusion: any NexusVaultExclusion) {
        self.backing = backing; self.exclusion = exclusion
    }
    public func load(_ scope: NexusVaultScope) throws -> NexusVaultLoad {
        try exclusion.withExclusive {
            guard let envelope = try read(scope) else { return .empty }
            if let intent = envelope.signOut {
                let recovery = try envelope.settlingCredential.map { stored in
                    try NexusVaultWrite(scope: scope, expectedRevision: stored.revision - 1, revision: stored.revision,
                        state: stored.state, writeID: stored.writeID, bytes: stored.bytes)
                }
                return .signOutRecovery(intent, envelope.credential?.publicRecord, recovery)
            }
            guard let record = envelope.credential else { throw NexusVaultError.malformedRecord }
            return .record(record.publicRecord)
        }
    }

    /// Idempotent only for exactly the same Rust write ID AND payload. A different
    /// process at the same revision cannot claim this receipt and send refresh.
    public func commit(_ write: NexusVaultWrite) throws -> NexusVaultReceipt {
        try exclusion.withExclusive {
            let current = try read(write.scope)
            let desired = StoredCredential(write)
            if let current, current.credential == desired {
                return NexusVaultReceipt(record: desired.publicRecord, signOutIntent: current.signOut)
            }
            let previousRevision = current?.credential?.revision ?? 0
            guard previousRevision == write.expectedRevision else { throw NexusVaultError.conflict }
            if let intent = current?.signOut, write.state != .revoked, intent.settlingWriteID != write.writeID {
                throw NexusVaultError.signOutPending
            }
            var next = current ?? VaultEnvelope(scope: write.scope)
            next.credential = desired
            let actual = try persist(next, scope: write.scope, replacing: current != nil)
            guard let record = actual.credential else { throw NexusVaultError.malformedRecord }
            return NexusVaultReceipt(record: record.publicRecord, signOutIntent: actual.signOut)
        }
    }

    /// Persist this fence BEFORE reporting sign-out intent accepted. A pending
    /// Rust write may settle only when its identity is explicitly supplied. The
    /// driver must call Rust begin_local_revoke before acknowledging that write.
    /// A crash leaves recovery visible even if the old write later commits Ready.
    public func beginSignOut(_ scope: NexusVaultScope, intentID: UUID,
                             settlingWrite: NexusVaultWrite? = nil) throws -> NexusSignOutIntent {
        if let settlingWrite, settlingWrite.scope != scope { throw NexusVaultError.invalidInput }
        return try exclusion.withExclusive {
            let current = try read(scope)
            if let intent = current?.signOut {
                guard intent.id == intentID, intent.settlingWriteID == settlingWrite?.writeID,
                      current?.settlingCredential == settlingWrite.map(StoredCredential.init) else { throw NexusVaultError.conflict }
                return intent
            }
            guard current != nil || settlingWrite != nil else { throw NexusVaultError.invalidInput }
            if let settlingWrite {
                let revision = current?.credential?.revision ?? 0
                let alreadyWritten = current?.credential == StoredCredential(settlingWrite)
                guard alreadyWritten || revision == settlingWrite.expectedRevision else { throw NexusVaultError.conflict }
            }
            var next = current ?? VaultEnvelope(scope: scope)
            next.signOut = NexusSignOutIntent(id: intentID, settlingWriteID: settlingWrite?.writeID)
            next.settlingCredential = settlingWrite.map(StoredCredential.init)
            let actual = try persist(next, scope: scope, replacing: current != nil)
            guard let intent = actual.signOut else { throw NexusVaultError.malformedRecord }
            return intent
        }
    }

    /// Clear the journal only AFTER Rust acknowledged the exact committed revoked
    /// record. This does not revoke a remote session or delete account data.
    public func finishSignOut(_ scope: NexusVaultScope, intentID: UUID, revokedWriteID: String) throws {
        guard validIdentity(revokedWriteID) else { throw NexusVaultError.invalidInput }
        try exclusion.withExclusive {
            guard var current = try read(scope), let record = current.credential,
                  record.state == .revoked, record.writeID == revokedWriteID else { throw NexusVaultError.conflict }
            if current.signOut == nil { return } // Exact terminal tombstone already settled.
            guard current.signOut?.id == intentID else { throw NexusVaultError.conflict }
            current.signOut = nil
            current.settlingCredential = nil
            _ = try persist(current, scope: scope, replacing: true)
        }
    }

    private func read(_ scope: NexusVaultScope) throws -> VaultEnvelope? {
        guard let bytes = try backing.read(key: scope.key) else { return nil }
        guard !bytes.isEmpty, bytes.count <= 256 * 1024 else { throw NexusVaultError.malformedRecord }
        let envelope: VaultEnvelope
        do { envelope = try JSONDecoder().decode(VaultEnvelope.self, from: bytes) }
        catch { throw NexusVaultError.malformedRecord }
        try envelope.validate(scope: scope)
        // We only write canonical own envelopes. Reject duplicate/unknown keys,
        // numeric coercions and damaged metadata instead of treating them empty.
        guard try encode(envelope) == bytes else { throw NexusVaultError.malformedRecord }
        return envelope
    }
    private func persist(_ next: VaultEnvelope, scope: NexusVaultScope, replacing: Bool) throws -> VaultEnvelope {
        try next.validate(scope: scope)
        let bytes = try encode(next)
        do { try backing.store(key: scope.key, bytes: bytes, replacing: replacing) }
        catch {
            // The OS may have committed before a reply was lost. Only exact
            // readback resolves it; a read failure or other record is unknown.
            if let actual = try? read(scope), actual == next { return actual }
            throw NexusVaultError.writeOutcomeUnknown
        }
        do {
            guard let actual = try read(scope), actual == next else { throw NexusVaultError.writeOutcomeUnknown }
            return actual
        } catch { throw NexusVaultError.writeOutcomeUnknown }
    }
}

private func encode(_ value: VaultEnvelope) throws -> Data {
    let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    let bytes = try encoder.encode(value)
    guard bytes.count <= 256 * 1024 else { throw NexusVaultError.invalidInput }
    return bytes
}
private func validIdentity(_ value: String) -> Bool {
    value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
}
private func digest(_ bytes: Data) -> String { SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined() }

/// Constructing this object performs no Keychain calls. Its immutable service is
/// separate from every legacy credential entry. Never supply a wildcard group.
public final class NexusKeychainVaultBacking: NexusVaultBacking, @unchecked Sendable {
    public static let service = "chat.nexus.rust-auth.vault.v1"
    private let accessGroup: String
    public init(accessGroup: String) throws {
        guard !accessGroup.isEmpty, accessGroup.utf8.count <= 255,
              accessGroup.utf8.allSatisfy({ (0x21...0x7e).contains($0) && $0 != 0x2a }) else { throw NexusVaultError.invalidInput }
        self.accessGroup = accessGroup
    }
    private func query(_ key: String) -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service, kSecAttrAccount as String: key,
            kSecAttrAccessGroup as String: accessGroup, kSecAttrSynchronizable as String: false]
        #if os(macOS)
        query[kSecUseDataProtectionKeychain as String] = true
        #endif
        return query
    }
    public func read(key: String) throws -> Data? {
        guard validIdentity(key) else { throw NexusVaultError.invalidInput }
        var query = query(key); query[kSecReturnData as String] = true; query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw NexusVaultError.keychainFailure(status) }
        guard let bytes = result as? Data else { throw NexusVaultError.malformedRecord }
        return bytes
    }
    public func store(key: String, bytes: Data, replacing: Bool) throws {
        guard validIdentity(key), !bytes.isEmpty, bytes.count <= 256 * 1024 else { throw NexusVaultError.invalidInput }
        var attributes: [String: Any] = [kSecValueData as String: bytes,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let status: OSStatus
        if replacing {
            status = SecItemUpdate(query(key) as CFDictionary, attributes as CFDictionary)
        } else {
            attributes.merge(query(key)) { _, new in new }
            status = SecItemAdd(attributes as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw NexusVaultError.keychainFailure(status) }
    }
}

/// All authorized processes must use this fixed filename in the SAME app-group
/// container, and must never unlink/replace it. flock is advisory; Keychain alone
/// is not CAS. This implementation must not be combined with uncoordinated writers.
public final class NexusVaultFileExclusion: NexusVaultExclusion, @unchecked Sendable {
    private let fileURL: URL
    private let local = NSLock()
    public init(sharedContainer: URL) throws {
        guard sharedContainer.isFileURL, sharedContainer.path.hasPrefix("/"), !sharedContainer.path.contains("\0") else { throw NexusVaultError.invalidInput }
        fileURL = sharedContainer.standardizedFileURL.appendingPathComponent("nexus-rust-auth-v1.lock", isDirectory: false)
    }
    public func withExclusive<T>(_ body: () throws -> T) throws -> T {
        guard local.try() else { throw NexusVaultError.lockBusy }
        defer { local.unlock() }
        let fd = open(fileURL.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { throw NexusVaultError.lockFailure(errno) }
        defer { _ = close(fd) }
        var status = stat()
        guard fstat(fd, &status) == 0, (status.st_mode & S_IFMT) == S_IFREG,
              status.st_uid == geteuid(), status.st_nlink == 1,
              (status.st_mode & (S_IRWXG | S_IRWXO)) == 0 else { throw NexusVaultError.lockFailure(EINVAL) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            if errno == EWOULDBLOCK || errno == EAGAIN { throw NexusVaultError.lockBusy }
            throw NexusVaultError.lockFailure(errno)
        }
        defer { _ = flock(fd, LOCK_UN) }
        return try body()
    }
}
