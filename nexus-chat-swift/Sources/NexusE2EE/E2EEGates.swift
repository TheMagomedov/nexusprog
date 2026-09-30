import CryptoKit
import Foundation

public enum E2EEGate {
    /// Outgoing plaintext can be displayed as sent only after ratchets and the
    /// ciphertext-only retry record are durable and the server ACK is verified.
    public static func sendBeforeDisplay<Encrypted: Sendable,
        Acknowledgement: Sendable, Displayed: Sendable>(
        prepareAndPersistRatchets: @Sendable () async throws -> Encrypted,
        persistCiphertextOutbox: @Sendable (Encrypted) async throws -> Void,
        transportCiphertextOnly: @Sendable (Encrypted) async throws
            -> Acknowledgement,
        verifyServerAcknowledgement: @Sendable (Acknowledgement) async throws
            -> Void,
        displayPlaintext: @Sendable (Acknowledgement) throws -> Displayed
    ) async throws -> Displayed {
        try E2EEReleaseGate.requireActivationAuthorized()
        return try await sendAfterReleaseAuthorization(
            prepareAndPersistRatchets: prepareAndPersistRatchets,
            persistCiphertextOutbox: persistCiphertextOutbox,
            transportCiphertextOnly: transportCiphertextOnly,
            verifyServerAcknowledgement: verifyServerAcknowledgement,
            displayPlaintext: displayPlaintext
        )
    }

    /// Internal qualification path for `@testable` ordering/vector tests.
    static func sendAfterReleaseAuthorization<Encrypted: Sendable,
        Acknowledgement: Sendable, Displayed: Sendable>(
        prepareAndPersistRatchets: @Sendable () async throws -> Encrypted,
        persistCiphertextOutbox: @Sendable (Encrypted) async throws -> Void,
        transportCiphertextOnly: @Sendable (Encrypted) async throws
            -> Acknowledgement,
        verifyServerAcknowledgement: @Sendable (Acknowledgement) async throws
            -> Void,
        displayPlaintext: @Sendable (Acknowledgement) throws -> Displayed
    ) async throws -> Displayed {
        let encrypted = try await prepareAndPersistRatchets()
        try await persistCiphertextOutbox(encrypted)
        let acknowledgement = try await transportCiphertextOnly(encrypted)
        try await verifyServerAcknowledgement(acknowledgement)
        return try displayPlaintext(acknowledgement)
    }

    /// The order is security-sensitive. UI never sees a new plaintext until
    /// signature/identity/decrypt/cache/ratchet/cursor stages have all passed.
    public static func receiveBeforeDisplay<Verified: Sendable,
        Displayed: Sendable>(
        readCommittedCache: @Sendable () async throws -> Verified?,
        verifySignedDeviceKey: @Sendable () async throws -> Void,
        pinIdentity: @Sendable () async throws -> Void,
        verifyOwnershipAndCiphertextHash: @Sendable () async throws -> Void,
        decryptAndBuildVerified: @Sendable () async throws -> Verified,
        stageEncryptedCache: @Sendable (Verified) async throws -> Void,
        persistAdvancedRatchet: @Sendable () async throws -> Void,
        commitProcessedCursor: @Sendable () async throws -> Void,
        display: @Sendable (Verified) throws -> Displayed
    ) async throws -> Displayed {
        try E2EEReleaseGate.requireActivationAuthorized()
        return try await receiveAfterReleaseAuthorization(
            readCommittedCache: readCommittedCache,
            verifySignedDeviceKey: verifySignedDeviceKey,
            pinIdentity: pinIdentity,
            verifyOwnershipAndCiphertextHash: verifyOwnershipAndCiphertextHash,
            decryptAndBuildVerified: decryptAndBuildVerified,
            stageEncryptedCache: stageEncryptedCache,
            persistAdvancedRatchet: persistAdvancedRatchet,
            commitProcessedCursor: commitProcessedCursor,
            display: display
        )
    }

    /// Internal qualification path for `@testable` ordering/vector tests.
    static func receiveAfterReleaseAuthorization<Verified: Sendable,
        Displayed: Sendable>(
        readCommittedCache: @Sendable () async throws -> Verified?,
        verifySignedDeviceKey: @Sendable () async throws -> Void,
        pinIdentity: @Sendable () async throws -> Void,
        verifyOwnershipAndCiphertextHash: @Sendable () async throws -> Void,
        decryptAndBuildVerified: @Sendable () async throws -> Verified,
        stageEncryptedCache: @Sendable (Verified) async throws -> Void,
        persistAdvancedRatchet: @Sendable () async throws -> Void,
        commitProcessedCursor: @Sendable () async throws -> Void,
        display: @Sendable (Verified) throws -> Displayed
    ) async throws -> Displayed {
        if let cached = try await readCommittedCache() {
            return try display(cached)
        }
        try await verifySignedDeviceKey()
        try await pinIdentity()
        try await verifyOwnershipAndCiphertextHash()
        let verified = try await decryptAndBuildVerified()
        try await stageEncryptedCache(verified)
        try await persistAdvancedRatchet()
        try await commitProcessedCursor()
        return try display(verified)
    }
}

public enum E2EERollbackError: Error, Equatable, Sendable {
    case invalidStateRecord
    case backupRestoreRejected
    case staleStateRejected
    case generationConflict
}

public struct E2EEStateRecord: Codable, Equatable, Sendable {
    public let generation: Int
    public let pickle: String
    public let pickleHash: String

    public init(generation: Int, pickle: String) throws {
        guard generation >= 1, !pickle.isEmpty else {
            throw E2EERollbackError.invalidStateRecord
        }
        self.generation = generation
        self.pickle = pickle
        self.pickleHash = Self.hash(pickle)
    }

    static func hash(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8))
            .map { String(format: "%02x", $0) }.joined()
    }

    func validate() throws {
        guard generation >= 1, !pickle.isEmpty, pickleHash.count == 64,
              Self.hash(pickle) == pickleHash
        else { throw E2EERollbackError.invalidStateRecord }
    }
}

public struct E2EESecureMarker: Codable, Equatable, Sendable {
    public let currentGeneration: Int
    public let currentHash: String
    public let pendingGeneration: Int?
    public let pendingHash: String?

    public init(
        currentGeneration: Int,
        currentHash: String,
        pendingGeneration: Int? = nil,
        pendingHash: String? = nil
    ) {
        self.currentGeneration = currentGeneration
        self.currentHash = currentHash
        self.pendingGeneration = pendingGeneration
        self.pendingHash = pendingHash
    }
}

public struct E2EEReconcileResult: Equatable, Sendable {
    public let record: E2EEStateRecord?
    public let marker: E2EESecureMarker?
    public let finalizePending: Bool
}

public enum E2EERollbackGuard {
    public static func reconcile(
        record: E2EEStateRecord?,
        marker: E2EESecureMarker?
    ) throws -> E2EEReconcileResult {
        if record == nil, marker == nil {
            return E2EEReconcileResult(
                record: nil,
                marker: nil,
                finalizePending: false
            )
        }
        guard let record, let marker else {
            throw E2EERollbackError.backupRestoreRejected
        }
        try record.validate()
        if record.generation == marker.currentGeneration,
           record.pickleHash == marker.currentHash
        {
            return E2EEReconcileResult(
                record: record,
                marker: marker,
                finalizePending: false
            )
        }
        if record.generation == marker.pendingGeneration,
           record.pickleHash == marker.pendingHash
        {
            return E2EEReconcileResult(
                record: record,
                marker: commit(record),
                finalizePending: true
            )
        }
        throw E2EERollbackError.staleStateRejected
    }

    public static func beginWrite(
        current: E2EESecureMarker?,
        next: E2EEStateRecord
    ) throws -> E2EESecureMarker {
        try next.validate()
        let generation = current?.currentGeneration ?? 0
        guard next.generation == generation + 1 else {
            throw E2EERollbackError.generationConflict
        }
        return E2EESecureMarker(
            currentGeneration: generation,
            currentHash: current?.currentHash ?? "",
            pendingGeneration: next.generation,
            pendingHash: next.pickleHash
        )
    }

    public static func commit(_ record: E2EEStateRecord)
        -> E2EESecureMarker
    {
        E2EESecureMarker(
            currentGeneration: record.generation,
            currentHash: record.pickleHash
        )
    }
}
