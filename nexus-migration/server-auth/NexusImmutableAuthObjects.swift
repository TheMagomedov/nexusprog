import Foundation
import CryptoKit
import Security

/// Private, inactive adapter proposal. A stored object is never an auth commit:
/// only the Rust executor may publish a guarded SQLite head referencing it.
public enum NexusImmutableObjectError: Error, Sendable, Equatable {
    case invalidReference
    case invalidPayload
    case invalidAccessGroup
    case objectMismatch
    case malformedReadback
    case unavailable(Int32)
    case writeOutcomeUnknown
}

public struct NexusImmutableObjectReference: Sendable, Equatable,
    CustomStringConvertible, CustomDebugStringConvertible {
    public static let service = "chat.nexus.auth-objects.v1"
    public static let maximumBytes: UInt64 = 512 * 1024
    public let selector: String
    public let payloadHash: String
    public let payloadLength: UInt64

    /// Values come from Rust ObjectRef. Swift validates its shape and bytes; it
    /// does not reimplement Rust's domain-separated object selector derivation.
    public init(service: String, selector: String, payloadHash: String,
                payloadLength: UInt64) throws {
        guard service == Self.service, selector.hasPrefix("authobj-v1:"),
              immutableIdentity(String(selector.dropFirst(11))),
              immutableIdentity(payloadHash), payloadLength > 0,
              payloadLength <= Self.maximumBytes else {
            throw NexusImmutableObjectError.invalidReference
        }
        self.selector = selector
        self.payloadHash = payloadHash
        self.payloadLength = payloadLength
    }

    public var description: String { "NexusImmutableObjectReference([REDACTED])" }
    public var debugDescription: String { description }

    fileprivate func verifies(_ bytes: Data) -> Bool {
        !bytes.isEmpty && UInt64(bytes.count) == payloadLength
            && UInt64(bytes.count) <= Self.maximumBytes
            && immutableDigest(bytes) == payloadHash
    }
}

public struct NexusImmutableObjectPut: Sendable,
    CustomStringConvertible, CustomDebugStringConvertible {
    public let reference: NexusImmutableObjectReference
    fileprivate let bytes: Data

    public init(reference: NexusImmutableObjectReference, bytes: Data) throws {
        guard reference.verifies(bytes) else { throw NexusImmutableObjectError.invalidPayload }
        self.reference = reference
        self.bytes = bytes
    }

    public var description: String { "NexusImmutableObjectPut([REDACTED])" }
    public var debugDescription: String { description }
}

/// This is actual object readback, not a SQLite HeadCommitReceipt. Feed its exact
/// selector and bytes to Rust; do not use it to release HTTP or authenticated UI.
public struct NexusImmutableObjectReadback: Sendable,
    CustomStringConvertible, CustomDebugStringConvertible {
    public let reference: NexusImmutableObjectReference
    public let bytesForRust: Data
    fileprivate init(reference: NexusImmutableObjectReference, bytes: Data) {
        self.reference = reference
        self.bytesForRust = bytes
    }
    public var description: String { "NexusImmutableObjectReadback([REDACTED])" }
    public var debugDescription: String { description }
}

public enum NexusImmutableAddResult: Sendable { case added, duplicate }

/// Intentionally contains no update, upsert, delete or enumeration operation.
public protocol NexusImmutableObjectBacking: Sendable {
    func add(_ put: NexusImmutableObjectPut) throws -> NexusImmutableAddResult
    func read(_ reference: NexusImmutableObjectReference) throws -> Data?
}

/// Immutable objects need no process-local CAS. Competing add calls are safe
/// only because every result is checked against exact actual bytes and SQLite
/// independently serializes all authoritative head changes.
public struct NexusImmutableAuthObjects: Sendable {
    private let backing: any NexusImmutableObjectBacking
    public init(backing: any NexusImmutableObjectBacking) { self.backing = backing }

    public func put(_ put: NexusImmutableObjectPut) throws -> NexusImmutableObjectReadback {
        // Even a lost/error reply may follow a committed add. Always reconcile
        // through actual readback. Missing never proves that add cannot finish.
        do { _ = try backing.add(put) } catch { /* Exact readback below is required. */ }
        let actual: Data?
        do { actual = try backing.read(put.reference) }
        catch { throw NexusImmutableObjectError.writeOutcomeUnknown }
        guard let bytes = actual else { throw NexusImmutableObjectError.writeOutcomeUnknown }
        guard put.reference.verifies(bytes), bytes == put.bytes else {
            throw NexusImmutableObjectError.objectMismatch
        }
        return NexusImmutableObjectReadback(reference: put.reference, bytes: bytes)
    }

    /// Nil means an exact object lookup returned Missing. Rust must never turn
    /// a missing object referenced by a current head into an empty account.
    public func read(_ reference: NexusImmutableObjectReference) throws -> NexusImmutableObjectReadback? {
        guard let bytes = try backing.read(reference) else { return nil }
        guard reference.verifies(bytes) else { throw NexusImmutableObjectError.objectMismatch }
        return NexusImmutableObjectReadback(reference: reference, bytes: bytes)
    }
}

/// Injectable synchronous Security boundary. Tests supply a fake implementation
/// and never invoke Security.framework. Its request dictionaries have exact
/// selectors; they are not exposed as an application API.
protocol NexusImmutableSecurityAPI: Sendable {
    func add(_ attributes: [String: Any]) -> OSStatus
    func copyMatching(_ query: [String: Any]) -> NexusImmutableSecurityRead
}

enum NexusImmutableSecurityRead: Sendable {
    case item(NexusImmutableSecurityItem)
    case missing
    case failure(OSStatus)
    case malformed

    /// One decoder is used by the actual Security call and injected raw-result
    /// tests. Never coerce absent/string metadata or arbitrary numeric truthiness.
    static func decode(status: OSStatus, result: CFTypeRef?) -> Self {
        if status == errSecItemNotFound { return .missing }
        guard status == errSecSuccess else { return .failure(status) }
        guard let item = NexusImmutableSecurityItem(result: result) else { return .malformed }
        return .item(item)
    }
}

struct NexusImmutableSecurityItem: Sendable {
    let bytes: Data
    let service: String
    let account: String
    let accessGroup: String
    let accessibility: String
    let synchronizable: Bool

    init?(result: CFTypeRef?) {
        guard let attributes = result as? [String: Any],
              let bytes = attributes[kSecValueData as String] as? Data,
              let service = attributes[kSecAttrService as String] as? String,
              let account = attributes[kSecAttrAccount as String] as? String,
              let accessGroup = attributes[kSecAttrAccessGroup as String] as? String,
              let accessibility = attributes[kSecAttrAccessible as String] as? String,
              let rawSync = attributes[kSecAttrSynchronizable as String],
              let synchronizable = Self.synchronizableFlag(rawSync) else {
            return nil
        }
        self.bytes = bytes
        self.service = service
        self.account = account
        self.accessGroup = accessGroup
        self.accessibility = accessibility
        self.synchronizable = synchronizable
    }

    private static func synchronizableFlag(_ value: Any) -> Bool? {
        let type = CFGetTypeID(value as CFTypeRef)
        if type == CFBooleanGetTypeID() { return value as? Bool }
        // Security.framework actually returns an integral CFNumber (q, 0) on
        // the qualified Simulator. Accept only the lossless integer flags 0/1;
        // floating values, strings and other numbers are malformed metadata.
        guard type == CFNumberGetTypeID(), let number = value as? NSNumber else { return nil }
        let actual = number as CFNumber
        guard !CFNumberIsFloatType(actual) else { return nil }
        var integer: Int64 = 0
        guard CFNumberGetValue(actual, .sInt64Type, &integer) else { return nil }
        switch integer {
        case 0: return false
        case 1: return true
        default: return nil
        }
    }
}

private struct NexusSystemImmutableSecurity: NexusImmutableSecurityAPI {
    func add(_ attributes: [String: Any]) -> OSStatus {
        SecItemAdd(attributes as CFDictionary, nil)
    }
    func copyMatching(_ query: [String: Any]) -> NexusImmutableSecurityRead {
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        return .decode(status: status, result: result)
    }
}

/// Exact, device-bound, add-only generic-password items. Both the catalog's
/// immutable objects and its installation binding validate metadata with the
/// returned bytes. A missing item is distinct from an unavailable Keychain.
struct NexusDeviceKeychainItems: Sendable {
    let accessGroup: String
    let security: any NexusImmutableSecurityAPI

    init(accessGroup: String, security: (any NexusImmutableSecurityAPI)? = nil) throws {
        guard !accessGroup.isEmpty, accessGroup.utf8.count <= 255,
              accessGroup.utf8.allSatisfy({ (0x21...0x7e).contains($0) && $0 != 0x2a }) else {
            throw NexusImmutableObjectError.invalidAccessGroup
        }
        self.accessGroup = accessGroup
        self.security = security ?? NexusSystemImmutableSecurity()
    }

    private func query(service: String, account: String) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessGroup as String: accessGroup,
            kSecAttrSynchronizable as String: false,
        ]
        #if os(macOS)
        query[kSecUseDataProtectionKeychain as String] = true
        #endif
        return query
    }

    func add(service: String, account: String, bytes: Data) throws -> NexusImmutableAddResult {
        var attributes = query(service: service, account: account)
        attributes[kSecValueData as String] = bytes
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        switch security.add(attributes) {
        case errSecSuccess: return .added
        case errSecDuplicateItem: return .duplicate
        default: throw NexusImmutableObjectError.writeOutcomeUnknown
        }
    }

    func read(service: String, account: String) throws -> Data? {
        var request = query(service: service, account: account)
        // A weaker existing protection must fail validation, even when the
        // selector matches. Read attributes and data in the same OS query.
        request[kSecReturnData as String] = true
        request[kSecReturnAttributes as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        switch security.copyMatching(request) {
        case let .item(item):
            guard item.service == service, item.account == account, item.accessGroup == accessGroup,
                  item.accessibility == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String,
                  item.synchronizable == false else { throw NexusImmutableObjectError.objectMismatch }
            return item.bytes
        case .missing: return nil
        case let .failure(status): throw NexusImmutableObjectError.unavailable(status)
        case .malformed: throw NexusImmutableObjectError.malformedReadback
        }
    }
}

/// Construction is inert. The signed host must be entitled to its access group.
public struct NexusImmutableKeychainObjects: NexusImmutableObjectBacking {
    private let items: NexusDeviceKeychainItems

    public init(accessGroup: String) throws {
        items = try NexusDeviceKeychainItems(accessGroup: accessGroup)
    }
    init(accessGroup: String, security: any NexusImmutableSecurityAPI) throws {
        items = try NexusDeviceKeychainItems(accessGroup: accessGroup, security: security)
    }
    init(items: NexusDeviceKeychainItems) { self.items = items }

    public func add(_ put: NexusImmutableObjectPut) throws -> NexusImmutableAddResult {
        try items.add(service: NexusImmutableObjectReference.service, account: put.reference.selector, bytes: put.bytes)
    }
    public func read(_ reference: NexusImmutableObjectReference) throws -> Data? {
        guard let bytes = try items.read(service: NexusImmutableObjectReference.service, account: reference.selector) else {
            return nil
        }
        guard !bytes.isEmpty, UInt64(bytes.count) <= NexusImmutableObjectReference.maximumBytes else {
            throw NexusImmutableObjectError.malformedReadback
        }
        return bytes
    }
}

private func immutableIdentity(_ value: String) -> Bool {
    value.utf8.count == 64
        && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
}
private func immutableDigest(_ bytes: Data) -> String {
    SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
}
