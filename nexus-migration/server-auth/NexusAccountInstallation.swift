import Darwin
import Foundation
import Security

public enum NexusAccountInstallationError: Error, Equatable, Sendable {
    case missingBinding, invalidBinding, readbackMismatch
}

/// Installation identity for exactly one isolated catalog per signed access group.
/// Only explicit provisioning assigns this item. Normal startup only observes it.
public struct NexusAccountInstallation: Sendable {
    public let databasePath: String
    public let instance: [UInt8]

    private static let service = "chat.nexus.auth-installation.v1"
    private static let account = "account-catalog"
    private static let directoryName = "NexusChat.AccountCatalog.v1"
    private static let queue = DispatchQueue(label: "chat.nexus.account-installation", qos: .userInitiated)

    private init(databasePath: String, instance: [UInt8]) {
        self.databasePath = databasePath
        self.instance = instance
    }

    public static func provisionNew(accessGroup: String) async throws -> Self {
        let items = try NexusDeviceKeychainItems(accessGroup: accessGroup)
        let path = try await onWorker {
            _ = try boundInstance(items)
            return try databasePath(createDirectory: true)
        }
        return try await provisionNew(path: path, items: items)
    }

    /// Obtains the expected identity without consulting SQLite or writing on a miss.
    public static func existing(accessGroup: String) async throws -> Self {
        let items = try NexusDeviceKeychainItems(accessGroup: accessGroup)
        return try await onWorker { try existing(path: databasePath(createDirectory: false), items: items) }
    }

    /// Only an installation with neither a binding nor a reserved directory
    /// belongs to the other startup path. An orphan on either side is recoverable.
    static func discover(accessGroup: String) async throws -> Self? {
        let items = try NexusDeviceKeychainItems(accessGroup: accessGroup)
        return try await onWorker {
            let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                       appropriateFor: nil, create: false)
            return try discover(applicationSupport: support, items: items)
        }
    }

    static func discover(applicationSupport: URL, items: NexusDeviceKeychainItems) throws -> Self? {
        let bytes = try boundInstance(items)
        let path: String
        do {
            path = try databasePath(applicationSupport: applicationSupport, createDirectory: false)
        } catch let error as POSIXError where error.code == .ENOENT && bytes == nil {
            return nil
        }
        if let bytes { return Self(databasePath: path, instance: bytes) }
        let directory = (path as NSString).deletingLastPathComponent
        var info = stat()
        guard lstat(directory, &info) == -1 else { throw NexusAccountInstallationError.missingBinding }
        guard errno == ENOENT else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        return nil
    }

    static func existing(path: String, items: NexusDeviceKeychainItems) throws -> Self {
        guard let bytes = try boundInstance(items) else { throw NexusAccountInstallationError.missingBinding }
        return Self(databasePath: path, instance: bytes)
    }

    static func provisionNew(
        path: String, items: NexusDeviceKeychainItems, transport: any NexusCatalogTransport = NexusCatalogCABI()
    ) async throws -> Self {
        try Task.checkCancellation()
        let candidate = try randomBytes(32)
        let reservation = try NexusAuthCatalogStorage(path: path, instance: candidate, owner: randomBytes(16),
            mode: .reserveInstallation, objects: NexusImmutableAuthObjects(backing: NexusImmutableKeychainObjects(items: items)),
            transport: transport)
        do {
            try await reservation.open()
            try Task.checkCancellation()
            let selected = try await onWorker {
                if let known = try boundInstance(items) { return known }
                // A lost Add reply can be recovered on a later read. A delayed
                // Add or concurrent issuer may win the Keychain uniqueness race.
                let add = try items.add(service: service, account: account, bytes: Data(candidate))
                guard let actual = try boundInstance(items) else { throw NexusImmutableObjectError.writeOutcomeUnknown }
                if case .added = add, actual != candidate { throw NexusAccountInstallationError.readbackMismatch }
                return actual
            }
            try await reservation.close()
            return Self(databasePath: path, instance: selected)
        } catch {
            try? await reservation.close()
            throw error
        }
    }

    private static func onWorker<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result { try work() }) }
        }
    }

    private static func boundInstance(_ items: NexusDeviceKeychainItems) throws -> [UInt8]? {
        guard let bytes = try items.read(service: service, account: account) else { return nil }
        guard bytes.count == 32, bytes.contains(where: { $0 != 0 }) else {
            throw NexusAccountInstallationError.invalidBinding
        }
        return Array(bytes)
    }

    static func randomBytes(_ count: Int) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = bytes.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, $0.count, $0.baseAddress!) }
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        guard bytes.contains(where: { $0 != 0 }) else { throw NexusAccountInstallationError.invalidBinding }
        return bytes
    }

    private static func databasePath(createDirectory: Bool) throws -> String {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                   appropriateFor: nil, create: false)
        return try databasePath(applicationSupport: support, createDirectory: createDirectory)
    }

    static func databasePath(applicationSupport: URL, createDirectory: Bool) throws -> String {
        // Accept the system /var alias on Apple devices. Never resolve a link
        // *inside* the installation and then create a directory at its target.
        let parent = applicationSupport.deletingLastPathComponent().path
        let base = parent.hasPrefix("/var/") ? "/private" + parent : parent
        func verifyCanonical(_ path: String) throws {
            guard let pointer = realpath(path, nil) else {
                let code = errno
                var entry = stat()
                if code == ENOENT, lstat(path, &entry) == 0 { throw POSIXError(.ELOOP) }
                throw POSIXError(.init(rawValue: code) ?? .EIO)
            }
            defer { free(pointer) }
            guard String(cString: pointer) == path else { throw POSIXError(.ELOOP) }
        }
        func createIfMissing(_ path: String) throws {
            if createDirectory && mkdir(path, 0o700) != 0 && errno != EEXIST {
                throw POSIXError(.init(rawValue: errno) ?? .EIO)
            }
        }
        try verifyCanonical(base)
        let support = base + "/" + applicationSupport.lastPathComponent
        try createIfMissing(support)
        try verifyCanonical(support)
        let directory = support + "/" + directoryName
        try createIfMissing(directory)
        return directory + "/heads.sqlite"
    }
}
