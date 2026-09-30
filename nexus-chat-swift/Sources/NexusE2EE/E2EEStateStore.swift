import CryptoKit
import Foundation
import Security

public protocol E2EEStorageKeyVault: Sendable {
    func existingKey(userID: String) async throws -> Data?
    func loadOrCreateKey(userID: String) async throws -> Data
    func deleteKey(userID: String) async throws
    func deleteAllKeys() async throws
}

public enum E2EEStateStoreError: Error, Equatable, Sendable {
    case invalidUser
    case invalidRecordName
    case keyGenerationFailed
    case keychainStatus(Int32)
    case storage
}

public actor KeychainE2EEStorageKeyVault: E2EEStorageKeyVault {
    private let service: String
    private let accessGroup: String?

    public init(
        service: String = "com.nexuscorp.chat.native.e2ee.storage.v1",
        accessGroup: String? = nil
    ) {
        self.service = service
        self.accessGroup = accessGroup
    }

    public func existingKey(userID: String) throws -> Data? {
        try E2EEReleaseGate.requireActivationAuthorized()
        let account = try account(userID)
        var query = baseQuery(account: account)
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data,
                  data.count == E2EECoreLimits.storageKeyBytes
            else { throw E2EEStateStoreError.storage }
            return data
        case errSecItemNotFound:
            return nil
        default:
            throw E2EEStateStoreError.keychainStatus(status)
        }
    }

    public func loadOrCreateKey(userID: String) throws -> Data {
        try E2EEReleaseGate.requireActivationAuthorized()
        if let existing = try existingKey(userID: userID) { return existing }
        var bytes = [UInt8](
            repeating: 0,
            count: E2EECoreLimits.storageKeyBytes
        )
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
            == errSecSuccess
        else { throw E2EEStateStoreError.keyGenerationFailed }
        let key = Data(bytes)
        _ = bytes.withUnsafeMutableBytes {
            $0.initializeMemory(as: UInt8.self, repeating: 0)
        }

        var insert = baseQuery(account: try account(userID))
        insert[kSecValueData] = key
        insert[kSecAttrAccessible] =
            kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        insert[kSecAttrSynchronizable] = kCFBooleanFalse
        let status = SecItemAdd(insert as CFDictionary, nil)
        if status == errSecDuplicateItem,
           let raced = try existingKey(userID: userID)
        { return raced }
        guard status == errSecSuccess else {
            throw E2EEStateStoreError.keychainStatus(status)
        }
        return key
    }

    public func deleteKey(userID: String) throws {
        let status = SecItemDelete(
            baseQuery(account: try account(userID)) as CFDictionary
        )
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw E2EEStateStoreError.keychainStatus(status)
        }
    }

    public func deleteAllKeys() throws {
        var query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
        ]
        if let accessGroup { query[kSecAttrAccessGroup] = accessGroup }
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw E2EEStateStoreError.keychainStatus(status)
        }
    }

    private func account(_ userID: String) throws -> String {
        guard !userID.isEmpty, userID.utf8.count <= 160,
              !userID.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              })
        else { throw E2EEStateStoreError.invalidUser }
        return "e2ee.storage.\(userID)"
    }

    private func baseQuery(account: String) -> [CFString: Any] {
        var query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
        ]
        if let accessGroup { query[kSecAttrAccessGroup] = accessGroup }
        return query
    }
}

/// Stores only opaque encrypted records. Crypto erase always deletes the
/// ThisDeviceOnly key before attempting best-effort filesystem cleanup.
public actor E2EELocalStateStore {
    private let root: URL
    private let keyVault: any E2EEStorageKeyVault
    private let fileManager: FileManager

    public init(
        root: URL,
        keyVault: any E2EEStorageKeyVault,
        fileManager: FileManager = .default
    ) {
        self.root = root
        self.keyVault = keyVault
        self.fileManager = fileManager
    }

    public func storageKey(userID: String) async throws -> Data {
        try E2EEReleaseGate.requireActivationAuthorized()
        return try await keyVault.loadOrCreateKey(userID: userID)
    }

    public func writeOpaqueRecord(
        _ data: Data,
        userID: String,
        name: String
    ) async throws {
        try E2EEReleaseGate.requireActivationAuthorized()
        guard data.count <= E2EECoreLimits.localCacheBytes else {
            throw E2EEStateStoreError.storage
        }
        _ = try await keyVault.loadOrCreateKey(userID: userID)
        let directory = directoryURL(userID: userID)
        let target = try recordURL(directory: directory, name: name)
        do {
            try fileManager.createDirectory(
                at: directory,
                withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
            )
            try data.write(to: target, options: [.atomic])
            try fileManager.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: target.path
            )
        } catch { throw E2EEStateStoreError.storage }
    }

    public func opaqueRecord(userID: String, name: String) async throws
        -> Data?
    {
        try E2EEReleaseGate.requireActivationAuthorized()
        guard try await keyVault.existingKey(userID: userID) != nil else {
            return nil
        }
        let target = try recordURL(
            directory: directoryURL(userID: userID),
            name: name
        )
        guard fileManager.fileExists(atPath: target.path) else { return nil }
        do {
            let data = try Data(contentsOf: target, options: [.mappedIfSafe])
            guard data.count <= E2EECoreLimits.localCacheBytes else {
                throw E2EEStateStoreError.storage
            }
            return data
        } catch { throw E2EEStateStoreError.storage }
    }

    public func wipeLocalUser(userID: String) async throws {
        // Key first: a crash after this boundary leaves only undecryptable bytes.
        try await keyVault.deleteKey(userID: userID)
        let directory = directoryURL(userID: userID)
        guard fileManager.fileExists(atPath: directory.path) else { return }
        do { try fileManager.removeItem(at: directory) }
        catch { throw E2EEStateStoreError.storage }
    }

    public func wipeAllLocalUsers() async throws {
        // As with per-user deletion, cryptographic erasure is the first and
        // authoritative boundary; encrypted files are removed afterwards.
        try await keyVault.deleteAllKeys()
        guard fileManager.fileExists(atPath: root.path) else { return }
        do { try fileManager.removeItem(at: root) }
        catch { throw E2EEStateStoreError.storage }
    }

    private func directoryURL(userID: String) -> URL {
        let digest = SHA256.hash(data: Data(userID.utf8))
            .map { String(format: "%02x", $0) }.joined()
        return root.appendingPathComponent(digest, isDirectory: true)
    }

    private func recordURL(directory: URL, name: String) throws -> URL {
        guard !name.isEmpty, name.utf8.count <= 96,
              name.unicodeScalars.allSatisfy({ scalar in
                  CharacterSet(
                      charactersIn:
                        "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_"
                  ).contains(scalar)
              })
        else { throw E2EEStateStoreError.invalidRecordName }
        return directory.appendingPathComponent(name, isDirectory: false)
    }
}
