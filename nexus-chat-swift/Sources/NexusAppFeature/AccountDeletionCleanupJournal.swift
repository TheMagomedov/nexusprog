import Foundation
import NexusDomain

struct AccountDeletionCleanupMarker: Codable, Equatable, Sendable {
    let userID: String
    let confirmedAt: Date

    init(userID: String, confirmedAt: Date) throws {
        guard NexusAccountIdentifierPolicy.isValid(userID) else {
            throw AccountDeletionCleanupJournalError.invalidMarker
        }
        self.userID = userID
        self.confirmedAt = confirmedAt
    }
}

enum AccountDeletionCleanupJournalError: Error, Equatable, Sendable {
    case invalidMarker
    case oversizedMarker
}

struct AccountLogoutCleanupMarker: Codable, Equatable, Sendable {
    let userID: String
    let requestedAt: Date

    init(userID: String, requestedAt: Date) throws {
        guard NexusAccountIdentifierPolicy.isValid(userID) else {
            throw AccountDeletionCleanupJournalError.invalidMarker
        }
        self.userID = userID
        self.requestedAt = requestedAt
    }
}

/// Non-secret crash-recovery intent for an explicit user logout. Unlike the
/// deletion journal it never authorizes E2EE erasure or an all-account purge.
/// Its cleanup is reversible for a future authenticated generation.
struct AccountLogoutCleanupJournal: Sendable {
    private static let maximumBytes = 4_096
    private let fileURL: URL

    init(root: URL) {
        fileURL = root.appendingPathComponent(
            "account-logout-cleanup-v1.json",
            isDirectory: false
        )
    }

    func record(_ marker: AccountLogoutCleanupMarker) throws {
        let data = try JSONEncoder.deletionJournal.encode(marker)
        guard data.count <= Self.maximumBytes else {
            throw AccountDeletionCleanupJournalError.oversizedMarker
        }
        let fileManager = FileManager.default
        try fileManager.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: fileURL, options: [.atomic])
        #if os(iOS)
        try fileManager.setAttributes(
            [
                .protectionKey:
                    FileProtectionType.completeUntilFirstUserAuthentication,
            ],
            ofItemAtPath: fileURL.path
        )
        #endif
    }

    func pendingMarker() throws -> AccountLogoutCleanupMarker? {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: fileURL.path) else { return nil }
        let attributes = try fileManager.attributesOfItem(atPath: fileURL.path)
        if let size = attributes[.size] as? NSNumber,
           size.intValue > Self.maximumBytes
        {
            throw AccountDeletionCleanupJournalError.oversizedMarker
        }
        let data = try Data(contentsOf: fileURL, options: [.mappedIfSafe])
        guard data.count <= Self.maximumBytes else {
            throw AccountDeletionCleanupJournalError.oversizedMarker
        }
        let decoded = try JSONDecoder.deletionJournal.decode(
            AccountLogoutCleanupMarker.self,
            from: data
        )
        return try AccountLogoutCleanupMarker(
            userID: decoded.userID,
            requestedAt: decoded.requestedAt
        )
    }

    func clear() throws {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: fileURL.path) else { return }
        try fileManager.removeItem(at: fileURL)
    }
}

/// A non-secret crash-recovery marker written immediately after the backend
/// has authoritatively confirmed deletion and before local key/data cleanup.
/// Cleanup operations are idempotent, so the marker can safely be replayed.
struct AccountDeletionCleanupJournal: Sendable {
    private static let maximumBytes = 4_096
    private let fileURL: URL
    private let emergencyFileURL: URL

    init(root: URL) {
        fileURL = root.appendingPathComponent(
            "account-deletion-cleanup-v1.json",
            isDirectory: false
        )
        emergencyFileURL = root.appendingPathComponent(
            "account-deletion-emergency-purge-v1",
            isDirectory: false
        )
    }

    func record(_ marker: AccountDeletionCleanupMarker) throws {
        let data = try JSONEncoder.deletionJournal.encode(marker)
        guard data.count <= Self.maximumBytes else {
            throw AccountDeletionCleanupJournalError.oversizedMarker
        }
        let fileManager = FileManager.default
        try fileManager.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: fileURL, options: [.atomic])
        #if os(iOS)
        try fileManager.setAttributes(
            [
                .protectionKey:
                    FileProtectionType.completeUntilFirstUserAuthentication,
            ],
            ofItemAtPath: fileURL.path
        )
        #endif
    }

    func pendingMarker() throws -> AccountDeletionCleanupMarker? {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: fileURL.path) else { return nil }
        let attributes = try fileManager.attributesOfItem(atPath: fileURL.path)
        if let size = attributes[.size] as? NSNumber,
           size.intValue > Self.maximumBytes
        {
            throw AccountDeletionCleanupJournalError.oversizedMarker
        }
        let data = try Data(contentsOf: fileURL, options: [.mappedIfSafe])
        guard data.count <= Self.maximumBytes else {
            throw AccountDeletionCleanupJournalError.oversizedMarker
        }
        let decoded = try JSONDecoder.deletionJournal.decode(
            AccountDeletionCleanupMarker.self,
            from: data
        )
        return try AccountDeletionCleanupMarker(
            userID: decoded.userID,
            confirmedAt: decoded.confirmedAt
        )
    }

    func clear() throws {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: fileURL.path) else { return }
        try fileManager.removeItem(at: fileURL)
    }

    func recordEmergencyPurgePending() throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(
            at: emergencyFileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data("pending-v1".utf8).write(
            to: emergencyFileURL,
            options: [.atomic]
        )
        #if os(iOS)
        try fileManager.setAttributes(
            [
                .protectionKey:
                    FileProtectionType.completeUntilFirstUserAuthentication,
            ],
            ofItemAtPath: emergencyFileURL.path
        )
        #endif
    }

    func hasEmergencyPurgePending() -> Bool {
        FileManager.default.fileExists(atPath: emergencyFileURL.path)
    }

    func clearEmergencyPurge() throws {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: emergencyFileURL.path) else {
            return
        }
        try fileManager.removeItem(at: emergencyFileURL)
    }

    /// Completes the emergency transaction in the only safe order: the
    /// untrusted source marker must leave the replay path before the durable
    /// emergency intent can be removed. If either operation fails, the
    /// emergency file remains and authentication stays fail-closed.
    func finalizeEmergencyPurge() throws {
        try quarantineInvalidMarker()
        try clearEmergencyPurge()
    }

    /// Removes an unreadable marker from the replay path. A bounded copy is
    /// retained only for local diagnostics; if the move fails, the corrupt
    /// source is deleted so startup cannot enter an infinite fail-closed loop.
    func quarantineInvalidMarker() throws {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: fileURL.path) else { return }
        let attributes = try fileManager.attributesOfItem(atPath: fileURL.path)
        if let size = attributes[.size] as? NSNumber,
           size.intValue > Self.maximumBytes
        {
            try fileManager.removeItem(at: fileURL)
            return
        }
        let invalidURL = fileURL.deletingPathExtension()
            .appendingPathExtension("invalid")
        if fileManager.fileExists(atPath: invalidURL.path) {
            try fileManager.removeItem(at: invalidURL)
        }
        do {
            try fileManager.moveItem(at: fileURL, to: invalidURL)
            #if os(iOS)
            try fileManager.setAttributes(
                [
                    .protectionKey:
                        FileProtectionType.completeUntilFirstUserAuthentication,
                ],
                ofItemAtPath: invalidURL.path
            )
            #endif
        } catch {
            try? fileManager.removeItem(at: fileURL)
            throw error
        }
    }
}

private extension JSONEncoder {
    static var deletionJournal: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}

private extension JSONDecoder {
    static var deletionJournal: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
