import CryptoKit
import Darwin
import Foundation
import NexusCore
import Security

public enum NexusRolloutStorageError: Error, Equatable, Sendable {
    case oversizedEnvelope
    case oversizedMonotonicRecord
    case corruptMonotonicRecord
    case unsafeStorage
    case fileSystem
    case keychainStatus(Int32)
}

private enum NexusRolloutStorageLimits {
    static let maximumMonotonicRecordBytes = 8 * 1_024
}

protocol NexusRolloutFileDurabilitySynchronizing: Sendable {
    func synchronizeFile(at url: URL) throws
    func synchronizeDirectory(at url: URL) throws
}

struct NexusPOSIXRolloutFileDurabilitySynchronizer:
    NexusRolloutFileDurabilitySynchronizing
{
    func synchronizeFile(at url: URL) throws {
        try synchronize(at: url, flags: O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
    }

    func synchronizeDirectory(at url: URL) throws {
        try synchronize(
            at: url,
            flags: O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_DIRECTORY
        )
    }

    private func synchronize(at url: URL, flags: Int32) throws {
        let descriptor = Darwin.open(url.path, flags)
        guard descriptor >= 0 else {
            throw NexusRolloutStorageError.fileSystem
        }
        defer { _ = Darwin.close(descriptor) }
        guard Darwin.fsync(descriptor) == 0 else {
            throw NexusRolloutStorageError.fileSystem
        }
    }
}

/// Scope names never contain the global label or raw account binding. Both
/// filesystem and Keychain identifiers use only this domain-separated digest.
struct NexusRolloutAuthorityStorageToken: Equatable, Sendable {
    let lowercaseHex: String

    init(domain: NexusRolloutAuthorityDomain) {
        var material = Data("NEXUS-ROLLOUT-AUTHORITY-V1\0".utf8)
        material.append(Data(domain.environment.rawValue.utf8))
        material.append(0)
        material.append(Data(domain.platform.rawValue.utf8))
        material.append(0)
        material.append(Data(domain.bundleID.utf8))
        material.append(0)
        switch domain.scope {
        case .global:
            material.append(Data([0]))
        case let .account(binding):
            material.append(Data([1]))
            material.append(Data(binding.rawValue.utf8))
        }
        lowercaseHex = Data(SHA256.hash(data: material)).lowercaseHex
    }
}

/// Protected exact-envelope cache. A payload digest names a logical immutable
/// slot; rewriting that slot is allowed only as an atomic wrapper repair/key
/// rotation and never grants authority without signature re-verification.
actor NexusProtectedRolloutEnvelopeCache:
    NexusRolloutEnvelopeCaching
{
    private let root: URL
    private let fileManager: FileManager
    private let durabilitySynchronizer:
        any NexusRolloutFileDurabilitySynchronizing

    init(
        root: URL,
        fileManager: FileManager = .default,
        durabilitySynchronizer:
            any NexusRolloutFileDurabilitySynchronizing =
                NexusPOSIXRolloutFileDurabilitySynchronizer()
    ) throws {
        guard root.isFileURL, !root.path.isEmpty else {
            throw NexusRolloutStorageError.unsafeStorage
        }
        self.root = root.standardizedFileURL
        self.fileManager = fileManager
        self.durabilitySynchronizer = durabilitySynchronizer
    }

    func store(
        _ signedEnvelope: Data,
        digest: NexusRolloutPayloadDigest,
        for domain: NexusRolloutAuthorityDomain
    ) throws {
        guard !signedEnvelope.isEmpty,
              signedEnvelope.count <= NexusRolloutLimits.maximumEnvelopeByteCount
        else {
            throw NexusRolloutStorageError.oversizedEnvelope
        }
        do {
            let directory = try prepareScopeDirectory(for: domain)
            let target = try slotURL(
                digest: digest,
                directory: directory
            )
            if fileManager.fileExists(atPath: target.path) {
                try requireOwnedRegularFile(target)
            }

            let temporary = directory.appendingPathComponent(
                ".pending-\(UUID().uuidString.lowercased())",
                isDirectory: false
            )
            guard temporary.deletingLastPathComponent() == directory else {
                throw NexusRolloutStorageError.unsafeStorage
            }
            defer { try? fileManager.removeItem(at: temporary) }
            let attributes = temporaryFileAttributes()
            guard fileManager.createFile(
                atPath: temporary.path,
                contents: signedEnvelope,
                attributes: attributes
            ) else {
                throw NexusRolloutStorageError.fileSystem
            }
            try requireOwnedRegularFile(temporary)
            try applyFileProtection(to: temporary)
            try excludeFromBackup(temporary)
            try durabilitySynchronizer.synchronizeFile(at: temporary)

            // POSIX rename is an atomic same-directory replacement and keeps
            // the already-applied protection/permissions of the new inode.
            guard Darwin.rename(temporary.path, target.path) == 0 else {
                throw NexusRolloutStorageError.fileSystem
            }
            try requireOwnedRegularFile(target)
            try applyFileProtection(to: target)
            try excludeFromBackup(target)
            try durabilitySynchronizer.synchronizeFile(at: target)
            try durabilitySynchronizer.synchronizeDirectory(at: directory)
        } catch let error as NexusRolloutStorageError {
            throw error
        } catch {
            throw NexusRolloutStorageError.fileSystem
        }
    }

    func load(
        digest: NexusRolloutPayloadDigest,
        for domain: NexusRolloutAuthorityDomain
    ) throws -> Data? {
        do {
            guard let directory = try existingScopeDirectory(for: domain) else {
                return nil
            }
            let target = try slotURL(
                digest: digest,
                directory: directory
            )
            guard fileManager.fileExists(atPath: target.path) else {
                return nil
            }
            try requireOwnedRegularFile(target)
            // Backup and Data Protection metadata are part of the trust
            // boundary, not a write-time hint. Repair then strictly re-check
            // them on every LKG read (simulator protection remains best-effort).
            try applyFileProtection(to: target)
            try excludeFromBackup(target)
            try durabilitySynchronizer.synchronizeFile(at: target)
            return try readOwnedRegularFile(at: target)
        } catch let error as NexusRolloutStorageError {
            throw error
        } catch {
            throw NexusRolloutStorageError.fileSystem
        }
    }

    func removeAll(
        except digest: NexusRolloutPayloadDigest?,
        for domain: NexusRolloutAuthorityDomain
    ) throws {
        do {
            guard let directory = try existingScopeDirectory(for: domain) else {
                return
            }
            let keptName = digest?.lowercaseHex
            let entries = try fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [
                    .isRegularFileKey, .isSymbolicLinkKey,
                ],
                options: []
            )
            var removals: [URL] = []
            for entry in entries {
                guard Self.hasDirectParent(entry, directory: directory) else {
                    throw NexusRolloutStorageError.unsafeStorage
                }
                let name = entry.lastPathComponent
                if name == keptName {
                    try requireOwnedRegularFile(entry)
                    continue
                }
                guard Self.isDigestSlotName(name)
                        || Self.isPendingSlotName(name)
                else {
                    throw NexusRolloutStorageError.unsafeStorage
                }
                try requireOwnedRegularFile(entry)
                removals.append(entry)
            }
            for entry in removals {
                try fileManager.removeItem(at: entry)
            }
            if !removals.isEmpty {
                try durabilitySynchronizer.synchronizeDirectory(at: directory)
            }
            if digest == nil {
                try fileManager.removeItem(at: directory)
                try durabilitySynchronizer.synchronizeDirectory(at: root)
            }
        } catch let error as NexusRolloutStorageError {
            throw error
        } catch {
            throw NexusRolloutStorageError.fileSystem
        }
    }

    private func prepareScopeDirectory(
        for domain: NexusRolloutAuthorityDomain
    ) throws -> URL {
        let createdRoot = !fileManager.fileExists(atPath: root.path)
        if createdRoot {
            try fileManager.createDirectory(
                at: root,
                withIntermediateDirectories: true,
                attributes: directoryAttributes()
            )
        }
        try hardenAndRequireOwnedDirectory(root)
        if createdRoot {
            try durabilitySynchronizer.synchronizeDirectory(at: root)
            try durabilitySynchronizer.synchronizeDirectory(
                at: root.deletingLastPathComponent()
            )
        }
        let directory = root.appendingPathComponent(
            NexusRolloutAuthorityStorageToken(domain: domain).lowercaseHex,
            isDirectory: true
        )
        guard directory.deletingLastPathComponent() == root else {
            throw NexusRolloutStorageError.unsafeStorage
        }
        let createdScopeDirectory = !fileManager.fileExists(
            atPath: directory.path
        )
        if createdScopeDirectory {
            try fileManager.createDirectory(
                at: directory,
                withIntermediateDirectories: false,
                attributes: directoryAttributes()
            )
        }
        try hardenAndRequireOwnedDirectory(directory)
        if createdScopeDirectory {
            try durabilitySynchronizer.synchronizeDirectory(at: directory)
            try durabilitySynchronizer.synchronizeDirectory(at: root)
        }
        return directory
    }

    private func existingScopeDirectory(
        for domain: NexusRolloutAuthorityDomain
    ) throws -> URL? {
        guard fileManager.fileExists(atPath: root.path) else { return nil }
        try hardenAndRequireOwnedDirectory(root)
        let directory = root.appendingPathComponent(
            NexusRolloutAuthorityStorageToken(domain: domain).lowercaseHex,
            isDirectory: true
        )
        guard directory.deletingLastPathComponent() == root else {
            throw NexusRolloutStorageError.unsafeStorage
        }
        guard fileManager.fileExists(atPath: directory.path) else {
            return nil
        }
        try hardenAndRequireOwnedDirectory(directory)
        return directory
    }

    private func slotURL(
        digest: NexusRolloutPayloadDigest,
        directory: URL
    ) throws -> URL {
        let target = directory.appendingPathComponent(
            digest.lowercaseHex,
            isDirectory: false
        )
        guard target.deletingLastPathComponent() == directory,
              Self.isDigestSlotName(target.lastPathComponent)
        else {
            throw NexusRolloutStorageError.unsafeStorage
        }
        return target
    }

    private func hardenAndRequireOwnedDirectory(_ url: URL) throws {
        let values = try url.resourceValues(forKeys: [
            .isDirectoryKey, .isSymbolicLinkKey,
        ])
        guard values.isDirectory == true,
              values.isSymbolicLink != true
        else {
            throw NexusRolloutStorageError.unsafeStorage
        }
        try fileManager.setAttributes(
            [.posixPermissions: NSNumber(value: 0o700)],
            ofItemAtPath: url.path
        )
        let attributes = try fileManager.attributesOfItem(atPath: url.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory,
              Self.isCurrentProcessOwner(attributes),
              Self.hasPrivatePermissions(attributes, expected: 0o700)
        else {
            throw NexusRolloutStorageError.unsafeStorage
        }
        try applyDirectoryProtection(to: url)
        try excludeFromBackup(url)
    }

    private func requireOwnedRegularFile(_ url: URL) throws {
        let values = try url.resourceValues(forKeys: [
            .isRegularFileKey, .isSymbolicLinkKey,
        ])
        let attributes = try fileManager.attributesOfItem(atPath: url.path)
        guard values.isRegularFile == true,
              values.isSymbolicLink != true,
              attributes[.type] as? FileAttributeType == .typeRegular,
              Self.isCurrentProcessOwner(attributes),
              Self.hasPrivatePermissions(attributes, expected: 0o600)
        else {
            throw NexusRolloutStorageError.unsafeStorage
        }
    }

    private func readOwnedRegularFile(at url: URL) throws -> Data {
        let descriptor = Darwin.open(
            url.path,
            O_RDONLY | O_CLOEXEC | O_NOFOLLOW
        )
        guard descriptor >= 0 else {
            throw NexusRolloutStorageError.unsafeStorage
        }
        defer { _ = Darwin.close(descriptor) }

        var information = stat()
        guard Darwin.fstat(descriptor, &information) == 0,
              information.st_mode & S_IFMT == S_IFREG,
              information.st_uid == Darwin.getuid(),
              information.st_mode & 0o777 == 0o600,
              information.st_size > 0,
              information.st_size
                  <= NexusRolloutLimits.maximumEnvelopeByteCount
        else {
            throw NexusRolloutStorageError.unsafeStorage
        }
        let count = Int(information.st_size)
        var data = Data(count: count)
        var offset = 0
        while offset < count {
            let readCount = data.withUnsafeMutableBytes { buffer -> Int in
                guard let base = buffer.baseAddress else { return -1 }
                return Darwin.read(
                    descriptor,
                    base.advanced(by: offset),
                    count - offset
                )
            }
            guard readCount > 0 else {
                throw NexusRolloutStorageError.fileSystem
            }
            offset += readCount
        }
        var extra: UInt8 = 0
        guard Darwin.read(descriptor, &extra, 1) == 0 else {
            throw NexusRolloutStorageError.unsafeStorage
        }
        return data
    }

    private func directoryAttributes() -> [FileAttributeKey: Any] {
        var attributes: [FileAttributeKey: Any] = [
            .posixPermissions: NSNumber(value: 0o700),
        ]
        #if os(iOS)
        attributes[.protectionKey] =
            FileProtectionType.completeUntilFirstUserAuthentication
        #endif
        return attributes
    }

    private func temporaryFileAttributes() -> [FileAttributeKey: Any] {
        var attributes: [FileAttributeKey: Any] = [
            .posixPermissions: NSNumber(value: 0o600),
        ]
        #if os(iOS)
        attributes[.protectionKey] =
            FileProtectionType.completeUntilFirstUserAuthentication
        #endif
        return attributes
    }

    private func applyDirectoryProtection(to url: URL) throws {
        #if os(iOS)
        try applyIOSFileProtection(to: url)
        #endif
    }

    private func applyFileProtection(to url: URL) throws {
        #if os(iOS)
        try applyIOSFileProtection(to: url)
        #endif
    }

    #if os(iOS)
    private func applyIOSFileProtection(to url: URL) throws {
        let expected = FileProtectionType.completeUntilFirstUserAuthentication
        #if targetEnvironment(simulator)
        try? fileManager.setAttributes(
            [.protectionKey: expected],
            ofItemAtPath: url.path
        )
        #else
        try fileManager.setAttributes(
            [.protectionKey: expected],
            ofItemAtPath: url.path
        )
        let attributes = try fileManager.attributesOfItem(atPath: url.path)
        let actual = attributes[.protectionKey]
        guard (actual as? FileProtectionType) == expected
                || (actual as? String) == expected.rawValue
        else {
            throw NexusRolloutStorageError.unsafeStorage
        }
        #endif
    }
    #endif

    private func excludeFromBackup(_ source: URL) throws {
        // Build a fresh URL so a pre-creation negative resource-value cache
        // cannot make Foundation skip or misread the xattr transition.
        let attributes = try fileManager.attributesOfItem(atPath: source.path)
        let isDirectory = attributes[.type] as? FileAttributeType
            == .typeDirectory
        var url = URL(
            fileURLWithPath: source.path,
            isDirectory: isDirectory
        )
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
        url.removeAllCachedResourceValues()
        let confirmed = try url.resourceValues(
            forKeys: [.isExcludedFromBackupKey]
        )
        #if os(iOS)
        guard confirmed.isExcludedFromBackup == true else {
            throw NexusRolloutStorageError.unsafeStorage
        }
        #else
        // macOS SwiftPM hosts do not provide the iOS backup contract and can
        // report a stale false value even after accepting the resource write.
        // The shipping iOS path above remains strict.
        _ = confirmed
        #endif
    }

    private static func isCurrentProcessOwner(
        _ attributes: [FileAttributeKey: Any]
    ) -> Bool {
        guard let owner = attributes[.ownerAccountID] as? NSNumber else {
            return false
        }
        return owner.uint32Value == Darwin.getuid()
    }

    private static func hasPrivatePermissions(
        _ attributes: [FileAttributeKey: Any],
        expected: UInt16
    ) -> Bool {
        guard let permissions = attributes[.posixPermissions] as? NSNumber else {
            return false
        }
        return permissions.uint16Value & 0o777 == expected
    }

    private static func isDigestSlotName(_ name: String) -> Bool {
        let bytes = Array(name.utf8)
        return bytes.count == 64 && bytes.allSatisfy { byte in
            (48 ... 57).contains(byte) || (97 ... 102).contains(byte)
        }
    }

    private static func hasDirectParent(
        _ entry: URL,
        directory: URL
    ) -> Bool {
        entry.isFileURL
            && entry.deletingLastPathComponent().standardizedFileURL.path
                == directory.standardizedFileURL.path
    }

    private static func isPendingSlotName(_ name: String) -> Bool {
        let prefix = ".pending-"
        guard name.hasPrefix(prefix) else { return false }
        let suffix = String(name.dropFirst(prefix.count))
        guard suffix.utf8.count == 36,
              let uuid = UUID(uuidString: suffix)
        else { return false }
        return uuid.uuidString.lowercased() == suffix
    }
}

/// One canonical Keychain item is the authoritative commit point for each
/// opaque scope. It is ThisDeviceOnly, non-synchronizable and updated with a
/// full-record compare-and-swap under a process-wide lock.
final class NexusKeychainRolloutMonotonicStateStore:
    NexusRolloutMonotonicStateStoring,
    @unchecked Sendable
{
    static let nativeService =
        "com.nexuscorp.chat.native.rollout.monotonic.v1"

    private static let operationLock = NSLock()

    private let service: String
    private let accessGroup: String?

    init(
        service: String = NexusKeychainRolloutMonotonicStateStore.nativeService,
        accessGroup: String? = nil
    ) {
        self.service = service
        self.accessGroup = accessGroup
    }

    func load(
        for domain: NexusRolloutAuthorityDomain
    ) async throws -> NexusRolloutCommittedState? {
        try Self.withOperationLock {
            try loadUnlocked(for: domain)
        }
    }

    func compareAndSwap(
        _ next: NexusRolloutCommittedState,
        expected: NexusRolloutCommittedState?,
        for domain: NexusRolloutAuthorityDomain
    ) async throws -> Bool {
        try Self.withOperationLock {
            let current = try loadUnlocked(for: domain)
            guard current == expected else { return false }
            let token = NexusRolloutAuthorityStorageToken(domain: domain)
            let data = try NexusRolloutMonotonicRecordCodec.encode(
                next,
                authorityToken: token
            )
            let query = baseQuery(authorityToken: token)
            if current == nil {
                var insertion = query
                insertion[kSecValueData] = data
                insertion[kSecAttrAccessible] =
                    kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
                insertion[kSecAttrSynchronizable] = kCFBooleanFalse
                let status = SecItemAdd(insertion as CFDictionary, nil)
                if status == errSecDuplicateItem { return false }
                guard status == errSecSuccess else {
                    throw NexusRolloutStorageError.keychainStatus(status)
                }
                return true
            }

            let update: [CFString: Any] = [
                kSecValueData: data,
                kSecAttrAccessible:
                    kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            ]
            let status = SecItemUpdate(
                query as CFDictionary,
                update as CFDictionary
            )
            if status == errSecItemNotFound { return false }
            guard status == errSecSuccess else {
                throw NexusRolloutStorageError.keychainStatus(status)
            }
            return true
        }
    }

    func remove(for domain: NexusRolloutAuthorityDomain) async throws {
        try Self.withOperationLock {
            let status = SecItemDelete(
                baseQuery(
                    authorityToken:
                        NexusRolloutAuthorityStorageToken(domain: domain)
                ) as CFDictionary
            )
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw NexusRolloutStorageError.keychainStatus(status)
            }
        }
    }

    private func loadUnlocked(
        for domain: NexusRolloutAuthorityDomain
    ) throws -> NexusRolloutCommittedState? {
        let token = NexusRolloutAuthorityStorageToken(domain: domain)
        var query = baseQuery(authorityToken: token)
        query[kSecReturnData] = true
        query[kSecReturnAttributes] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess,
              let row = result as? [CFString: Any],
              let data = row[kSecValueData] as? Data,
              data.count <= NexusRolloutStorageLimits
                  .maximumMonotonicRecordBytes,
              Self.matchesExpectedAccessibility(
                  row[kSecAttrAccessible]
              ),
              Self.isExplicitlyNonSynchronizable(
                  row[kSecAttrSynchronizable]
              )
        else {
            if status != errSecSuccess {
                throw NexusRolloutStorageError.keychainStatus(status)
            }
            throw NexusRolloutStorageError.corruptMonotonicRecord
        }
        return try NexusRolloutMonotonicRecordCodec.decode(
            data,
            expectedAuthorityToken: token
        )
    }

    private func baseQuery(
        authorityToken: NexusRolloutAuthorityStorageToken
    ) -> [CFString: Any] {
        var query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: authorityToken.lowercaseHex,
            kSecAttrSynchronizable: kCFBooleanFalse as Any,
        ]
        if let accessGroup { query[kSecAttrAccessGroup] = accessGroup }
        return query
    }

    private static func withOperationLock<T>(
        _ operation: () throws -> T
    ) rethrows -> T {
        operationLock.lock()
        defer { operationLock.unlock() }
        return try operation()
    }

    static func matchesExpectedAccessibility(_ value: Any?) -> Bool {
        (value as? String)
            == (kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
    }

    static func isExplicitlyNonSynchronizable(_ value: Any?) -> Bool {
        if value == nil { return true }
        if let boolean = value as? Bool { return !boolean }
        if let number = value as? NSNumber { return !number.boolValue }
        return false
    }
}

enum NexusRolloutMonotonicRecordCodec {
    private static let schema = "nexus.rollout.monotonic-state.v1"

    private struct Record: Codable {
        let schema: String
        let authorityToken: String
        let version: String
        let payloadDigest: String
        let issuedAt: Double
        let expiresAt: Double
        let disablesAllFeatures: Bool
        let disabledFeatures: [String]
        let positiveTimeWasValidated: Bool
        let trustedTimeAnchor: Anchor?
    }

    private struct Anchor: Codable {
        let bootSessionIdentifier: String
        let bootObservedWallTime: Double
        let bootTrustedWallTime: Double
        let latestTrustedWallTimeFloor: Double
        let bootSystemUptime: Double
    }

    static func encode(
        _ state: NexusRolloutCommittedState,
        authorityToken: NexusRolloutAuthorityStorageToken
    ) throws -> Data {
        let anchor = state.trustedTimeAnchor.map {
            Anchor(
                bootSessionIdentifier: $0.bootSessionIdentifier.bytes
                    .lowercaseHex,
                bootObservedWallTime:
                    $0.bootObservedWallTime.timeIntervalSince1970,
                bootTrustedWallTime:
                    $0.bootTrustedWallTime.timeIntervalSince1970,
                latestTrustedWallTimeFloor:
                    $0.latestTrustedWallTimeFloor.timeIntervalSince1970,
                bootSystemUptime: $0.bootSystemUptime
            )
        }
        let record = Record(
            schema: schema,
            authorityToken: authorityToken.lowercaseHex,
            version: String(state.version),
            payloadDigest: state.payloadDigest.lowercaseHex,
            issuedAt: state.issuedAt.timeIntervalSince1970,
            expiresAt: state.expiresAt.timeIntervalSince1970,
            disablesAllFeatures:
                state.stickyRestrictions.disablesAllFeatures,
            disabledFeatures: state.stickyRestrictions.disabledFeatures
                .map(\.rawValue)
                .sorted(),
            positiveTimeWasValidated: state.positiveTimeWasValidated,
            trustedTimeAnchor: anchor
        )
        let data = try encoder().encode(record)
        guard data.count
                <= NexusRolloutStorageLimits.maximumMonotonicRecordBytes
        else {
            throw NexusRolloutStorageError.oversizedMonotonicRecord
        }
        return data
    }

    static func decode(
        _ data: Data,
        expectedAuthorityToken: NexusRolloutAuthorityStorageToken
    ) throws -> NexusRolloutCommittedState {
        guard data.count
                <= NexusRolloutStorageLimits.maximumMonotonicRecordBytes
        else {
            throw NexusRolloutStorageError.oversizedMonotonicRecord
        }
        do {
            let record = try decoder().decode(Record.self, from: data)
            guard record.schema == schema,
                  record.authorityToken == expectedAuthorityToken.lowercaseHex,
                  Self.isCanonicalDecimal(record.version),
                  let version = UInt64(record.version),
                  version > 0,
                  record.issuedAt.isFinite,
                  record.expiresAt.isFinite,
                  record.disabledFeatures == record.disabledFeatures.sorted(),
                  Set(record.disabledFeatures).count
                      == record.disabledFeatures.count
            else {
                throw NexusRolloutStorageError.corruptMonotonicRecord
            }
            let digest = try NexusRolloutPayloadDigest(
                bytes: try Data(lowercaseHex: record.payloadDigest)
            )
            let disabled = try Set(record.disabledFeatures.map { raw in
                guard let feature = NexusFeature(rawValue: raw) else {
                    throw NexusRolloutStorageError.corruptMonotonicRecord
                }
                return feature
            })
            let anchor: NexusRolloutTrustedTimeAnchor?
            if let stored = record.trustedTimeAnchor {
                guard stored.bootObservedWallTime.isFinite,
                      stored.bootTrustedWallTime.isFinite,
                      stored.latestTrustedWallTimeFloor.isFinite,
                      stored.bootSystemUptime.isFinite
                else {
                    throw NexusRolloutStorageError.corruptMonotonicRecord
                }
                anchor = NexusRolloutTrustedTimeAnchor(
                    bootSessionIdentifier:
                        try NexusRolloutBootSessionIdentifier(
                            bytes: try Data(
                                lowercaseHex: stored.bootSessionIdentifier
                            )
                        ),
                    bootObservedWallTime: Date(
                        timeIntervalSince1970: stored.bootObservedWallTime
                    ),
                    bootTrustedWallTime: Date(
                        timeIntervalSince1970: stored.bootTrustedWallTime
                    ),
                    latestTrustedWallTimeFloor: Date(
                        timeIntervalSince1970:
                            stored.latestTrustedWallTimeFloor
                    ),
                    bootSystemUptime: stored.bootSystemUptime
                )
            } else {
                anchor = nil
            }
            let state = try NexusRolloutCommittedState(
                version: version,
                payloadDigest: digest,
                issuedAt: Date(timeIntervalSince1970: record.issuedAt),
                expiresAt: Date(timeIntervalSince1970: record.expiresAt),
                stickyRestrictions: NexusRolloutStickyRestrictions(
                    disablesAllFeatures: record.disablesAllFeatures,
                    disabledFeatures: disabled
                ),
                positiveTimeWasValidated: record.positiveTimeWasValidated,
                trustedTimeAnchor: anchor
            )
            guard try encode(
                state,
                authorityToken: expectedAuthorityToken
            ) == data else {
                throw NexusRolloutStorageError.corruptMonotonicRecord
            }
            return state
        } catch let error as NexusRolloutStorageError {
            throw error
        } catch {
            throw NexusRolloutStorageError.corruptMonotonicRecord
        }
    }

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    private static func decoder() -> JSONDecoder { JSONDecoder() }

    private static func isCanonicalDecimal(_ value: String) -> Bool {
        let bytes = Array(value.utf8)
        return !bytes.isEmpty
            && bytes.allSatisfy { (48 ... 57).contains($0) }
            && (bytes.count == 1 || bytes[0] != 48)
    }
}

private extension Data {
    var lowercaseHex: String {
        map { String(format: "%02x", $0) }.joined()
    }

    init(lowercaseHex: String) throws {
        let bytes = Array(lowercaseHex.utf8)
        guard bytes.count.isMultiple(of: 2),
              bytes.allSatisfy({ byte in
                  (48 ... 57).contains(byte) || (97 ... 102).contains(byte)
              })
        else {
            throw NexusRolloutStorageError.corruptMonotonicRecord
        }
        var result = Data(capacity: bytes.count / 2)
        for index in stride(from: 0, to: bytes.count, by: 2) {
            func nibble(_ byte: UInt8) -> UInt8 {
                byte <= 57 ? byte - 48 : byte - 97 + 10
            }
            result.append(nibble(bytes[index]) << 4 | nibble(bytes[index + 1]))
        }
        self = result
    }
}
