import Foundation
import Security

struct LegacyCredentialKeychainRow: Equatable, Sendable {
    let service: String?
    let data: Data
    let persistentReference: Data?

    init(
        service: String?,
        data: Data,
        persistentReference: Data? = nil
    ) {
        self.service = service
        self.data = data
        self.persistentReference = persistentReference
    }
}

protocol KeychainCredentialBacking: Sendable {
    func readNativeData(key: String) throws -> Data?
    func writeNativeData(_ data: Data, key: String) throws
    func deleteNativeData(key: String) throws
    func deleteAllNativeData() throws

    func readLegacyRows(key: String) throws -> [LegacyCredentialKeychainRow]
    func writeLegacyData(
        _ data: Data,
        key: String,
        row: LegacyCredentialKeychainRow
    ) throws
    func deleteLegacyData(
        key: String,
        row: LegacyCredentialKeychainRow
    ) throws
}

struct SecurityKeychainCredentialBacking: KeychainCredentialBacking {
    let service: String
    let accessGroup: String?

    func readNativeData(key: String) throws -> Data? {
        var query = baseQuery(key: key, includeService: true)
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess: return try Self.decodeNativeData(from: result)
        case errSecItemNotFound: return nil
        default: throw KeychainVaultError.unexpectedStatus(status)
        }
    }

    static func decodeNativeData(from result: Any?) throws -> Data {
        guard let data = result as? Data else {
            // A successful status with a different runtime shape is not the
            // same as an absent native credential. Treating it as nil could
            // let migration overwrite an unreadable native session.
            throw KeychainVaultError.invalidPayload
        }
        return data
    }

    func writeNativeData(_ data: Data, key: String) throws {
        let query = baseQuery(key: key, includeService: true)
        let update: [CFString: Any] = [kSecValueData: data]
        let updateStatus = SecItemUpdate(
            query as CFDictionary,
            update as CFDictionary
        )
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else {
            throw KeychainVaultError.unexpectedStatus(updateStatus)
        }
        var insert = query
        insert[kSecValueData] = data
        // Background refresh is allowed after first unlock. Keep the existing
        // device-only accessibility class during the backing extraction.
        insert[kSecAttrAccessible] =
            kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let insertStatus = SecItemAdd(insert as CFDictionary, nil)
        guard insertStatus == errSecSuccess else {
            throw KeychainVaultError.unexpectedStatus(insertStatus)
        }
    }

    func deleteNativeData(key: String) throws {
        let status = SecItemDelete(
            baseQuery(key: key, includeService: true) as CFDictionary
        )
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainVaultError.unexpectedStatus(status)
        }
    }

    func deleteAllNativeData() throws {
        var query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
        ]
        if let accessGroup { query[kSecAttrAccessGroup] = accessGroup }
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainVaultError.unexpectedStatus(status)
        }
    }

    func readLegacyRows(key: String) throws -> [LegacyCredentialKeychainRow] {
        var query = baseQuery(key: key, includeService: false)
        query[kSecReturnData] = true
        query[kSecReturnAttributes] = true
        query[kSecReturnPersistentRef] = true
        query[kSecMatchLimit] = kSecMatchLimitAll
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess else {
            throw KeychainVaultError.unexpectedStatus(status)
        }
        return try Self.decodeLegacyRows(
            from: result,
            nativeService: service
        )
    }

    static func decodeLegacyRows(
        from result: Any?,
        nativeService: String
    ) throws -> [LegacyCredentialKeychainRow] {
        let rows: [[CFString: Any]]
        if let many = result as? [[CFString: Any]] {
            rows = many
        } else if let one = result as? [CFString: Any] {
            rows = [one]
        } else {
            throw KeychainVaultError.invalidPayload
        }
        guard !rows.isEmpty else {
            throw KeychainVaultError.invalidPayload
        }
        return try rows.compactMap { row in
            let rowService: String?
            if let encodedService = row[kSecAttrService] {
                guard let service = encodedService as? String else {
                    throw KeychainVaultError.invalidPayload
                }
                rowService = service
            } else {
                // Generic-password rows can omit an explicit service. Keep
                // supporting those deployed Flutter rows, but reject a service
                // attribute whose runtime type drifted instead of treating it
                // as the same legacy namespace.
                rowService = nil
            }
            guard rowService != nativeService else { return nil }
            guard let data = row[kSecValueData] as? Data else {
                // errSecSuccess with a non-native row but no value bytes is
                // corruption/shape drift, never evidence that legacy is empty.
                throw KeychainVaultError.invalidPayload
            }
            guard let persistentReference = row[kSecValuePersistentRef] as? Data,
                  !persistentReference.isEmpty,
                  persistentReference.count <=
                    maximumLegacyPersistentReferenceBytes
            else {
                // Mutation must address this exact row. Falling back to an
                // account/service query is unsafe because service can be nil.
                throw KeychainVaultError.invalidPayload
            }
            return LegacyCredentialKeychainRow(
                service: rowService,
                data: data,
                persistentReference: persistentReference
            )
        }
    }

    static func exactLegacyMutationQuery(
        for row: LegacyCredentialKeychainRow
    ) throws -> [CFString: Any] {
        guard let persistentReference = row.persistentReference,
              !persistentReference.isEmpty,
              persistentReference.count <=
                maximumLegacyPersistentReferenceBytes
        else { throw KeychainVaultError.invalidPayload }
        return [
            kSecClass: kSecClassGenericPassword,
            kSecValuePersistentRef: persistentReference,
        ]
    }

    func writeLegacyData(
        _ data: Data,
        key: String,
        row: LegacyCredentialKeychainRow
    ) throws {
        let query = try Self.exactLegacyMutationQuery(for: row)
        let status = SecItemUpdate(
            query as CFDictionary,
            [kSecValueData: data] as CFDictionary
        )
        guard status == errSecSuccess else {
            throw KeychainVaultError.unexpectedStatus(status)
        }
    }

    func deleteLegacyData(
        key: String,
        row: LegacyCredentialKeychainRow
    ) throws {
        let query = try Self.exactLegacyMutationQuery(for: row)
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainVaultError.unexpectedStatus(status)
        }
    }

    private func baseQuery(
        key: String,
        includeService: Bool
    ) -> [CFString: Any] {
        var query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrAccount: key,
        ]
        if includeService { query[kSecAttrService] = service }
        if let accessGroup { query[kSecAttrAccessGroup] = accessGroup }
        return query
    }

    private static let maximumLegacyPersistentReferenceBytes = 4 * 1_024
}
