import Foundation

#if os(iOS) && canImport(NexusE2EECoreC)
import Darwin
import NexusE2EECoreC
#endif

public enum E2EECoreLimits {
    public static let requestBytes = 2 * 1_024 * 1_024
    public static let responseBytes = 4 * 1_024 * 1_024
    public static let storageKeyBytes = 32
    public static let plaintextBytes = 128 * 1_024
    public static let localCacheBytes = 512 * 1_024
    public static let maximumOneTimeKeys = 100
}

public enum E2EECoreError: Error, Equatable, Sendable {
    case unavailable
    case malformedResponse
    case requestTooLarge
    case invalidStorageKey
    case invalidRequest
    case invalidPickle
    case invalidKey
    case invalidKeySignature
    case invalidMessage
    case invalidPayload
    case envelopeMismatch
    case commitmentMismatch
    case encryptFailed
    case decryptFailed
    case internalError

    init(code: String) {
        self = switch code {
        case "request_too_large": .requestTooLarge
        case "invalid_storage_key": .invalidStorageKey
        case "invalid_request": .invalidRequest
        case "invalid_pickle": .invalidPickle
        case "invalid_key": .invalidKey
        case "invalid_key_signature": .invalidKeySignature
        case "invalid_message": .invalidMessage
        case "invalid_payload": .invalidPayload
        case "envelope_mismatch": .envelopeMismatch
        case "commitment_mismatch": .commitmentMismatch
        case "encrypt_failed": .encryptFailed
        case "decrypt_failed": .decryptFailed
        default: .internalError
        }
    }
}

extension E2EECoreError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .unavailable:
            "Защищённое ядро недоступно в этой сборке"
        case .requestTooLarge, .invalidPayload:
            "Защищённые данные превышают допустимый формат"
        case .invalidKeySignature, .invalidKey:
            "Проверка ключа устройства не пройдена"
        case .envelopeMismatch, .commitmentMismatch:
            "Целостность защищённого сообщения не подтверждена"
        case .invalidPickle, .invalidMessage, .decryptFailed:
            "Не удалось безопасно открыть сообщение"
        case .encryptFailed:
            "Не удалось безопасно подготовить сообщение"
        default:
            "Защищённая операция отклонена"
        }
    }
}

public protocol E2EECoreRawCalling: Sendable {
    func call(request: Data, storageKey: Data) async throws -> Data
}

/// Bounded C-ABI bridge. Responses can contain secret state and therefore are
/// copied directly into `Data`, never formatted or logged as `String`.
public actor NativeE2EECore: E2EECoreRawCalling {
    public init() {}

    public func call(request: Data, storageKey: Data) throws -> Data {
        try E2EEReleaseGate.requireCoreRequestAllowed(request)
        return try callAfterReleaseAuthorization(
            request: request,
            storageKey: storageKey
        )
    }

    /// Internal qualification path for `@testable` vector/ABI tests. Shipping
    /// targets cannot call this release-gate bypass across the module boundary.
    func callAfterReleaseAuthorization(
        request: Data,
        storageKey: Data
    ) throws -> Data {
        guard request.count <= E2EECoreLimits.requestBytes else {
            throw E2EECoreError.requestTooLarge
        }
        guard storageKey.count == E2EECoreLimits.storageKeyBytes else {
            throw E2EECoreError.invalidStorageKey
        }

        #if os(iOS) && canImport(NexusE2EECoreC)
        return try request.withUnsafeBytes { requestBytes in
            try storageKey.withUnsafeBytes { keyBytes in
                guard let requestAddress = requestBytes.baseAddress?
                    .assumingMemoryBound(to: UInt8.self),
                    let keyAddress = keyBytes.baseAddress?
                    .assumingMemoryBound(to: UInt8.self),
                    let result = nexus_e2ee_call(
                        requestAddress,
                        request.count,
                        keyAddress,
                        storageKey.count
                    )
                else { throw E2EECoreError.internalError }
                defer { nexus_e2ee_string_free(result) }

                let length = strnlen(
                    result,
                    E2EECoreLimits.responseBytes + 1
                )
                guard length <= E2EECoreLimits.responseBytes else {
                    throw E2EECoreError.malformedResponse
                }
                return Data(bytes: result, count: length)
            }
        }
        #else
        throw E2EECoreError.unavailable
        #endif
    }
}

public protocol E2EECoreOperation: Encodable, Sendable {
    associatedtype Response: Decodable & Sendable
}

public actor E2EECoreClient {
    private let core: any E2EECoreRawCalling

    public init(core: any E2EECoreRawCalling = NativeE2EECore()) {
        self.core = core
    }

    public func execute<Operation: E2EECoreOperation>(
        _ operation: Operation,
        storageKey: Data
    ) async throws -> Operation.Response {
        if !(operation is E2EEVersionOperation) {
            try E2EEReleaseGate.requireActivationAuthorized()
        }
        return try await executeAfterReleaseAuthorization(
            operation,
            storageKey: storageKey
        )
    }

    /// Internal qualification path for `@testable` golden-vector tests. The
    /// public entry point above always evaluates release readiness first.
    func executeAfterReleaseAuthorization<Operation: E2EECoreOperation>(
        _ operation: Operation,
        storageKey: Data
    ) async throws -> Operation.Response {
        guard storageKey.count == E2EECoreLimits.storageKeyBytes else {
            throw E2EECoreError.invalidStorageKey
        }
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.outputFormatting = [.sortedKeys]
        let request = try encoder.encode(operation)
        guard request.count <= E2EECoreLimits.requestBytes else {
            throw E2EECoreError.requestTooLarge
        }
        let response: Data
        if let nativeCore = core as? NativeE2EECore {
            response = try await nativeCore.callAfterReleaseAuthorization(
                request: request,
                storageKey: storageKey
            )
        } else {
            response = try await core.call(
                request: request,
                storageKey: storageKey
            )
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let envelope = try? decoder.decode(
            E2EECoreResponseEnvelope<Operation.Response>.self,
            from: response
        ) else { throw E2EECoreError.malformedResponse }
        if envelope.ok, let result = envelope.result { return result }
        if let code = envelope.error?.code {
            throw E2EECoreError(code: code)
        }
        throw E2EECoreError.malformedResponse
    }
}

private struct E2EECoreResponseEnvelope<Result: Decodable & Sendable>:
    Decodable, Sendable
{
    let ok: Bool
    let result: Result?
    let error: Failure?

    struct Failure: Decodable, Sendable { let code: String }
}

public struct E2EECoreVersion: Codable, Equatable, Sendable {
    public let apiVersion: Int
    public let algorithm: String
    public let vodozemac: String
}

public struct E2EEVersionOperation: E2EECoreOperation {
    public typealias Response = E2EECoreVersion
    private let op = "version"
    public init() {}
}

public struct E2EEDeviceIdentity: Codable, Equatable, Sendable {
    public let curve25519: String
    public let ed25519: String
}

public struct E2EEUnsignedKeyObject: Codable, Equatable, Sendable {
    public let algorithm: String
    public let deviceID: String
    public let identityCurve25519: String
    public let identityEd25519: String
    public let key: String
    public let keyID: String
    public let keyType: String
    public let version: Int
}

public struct E2EESignedKeyObject: Codable, Equatable, Sendable {
    public let algorithm: String
    public let deviceID: String
    public let identityCurve25519: String
    public let identityEd25519: String
    public let key: String
    public let keyID: String
    public let keyType: String
    public let version: Int
    public let signatureEd25519: String
}

public struct E2EEDeviceKeyBundle: Codable, Equatable, Sendable {
    public let algorithm: String
    public let deviceID: String
    public let identityKey: E2EEDeviceIdentity
    public let oneTimeKeys: [E2EESignedKeyObject]
    public let signedPrekey: E2EESignedKeyObject
    public let version: Int
}

public struct E2EECreateAccountResult: Codable, Equatable, Sendable {
    public let accountPickle: String
    public let bundle: E2EEDeviceKeyBundle
}

public struct E2EECreateAccountOperation: E2EECoreOperation {
    public typealias Response = E2EECreateAccountResult
    private let op = "create_account"
    public let deviceID: String
    public let oneTimeKeyCount: Int

    public init(deviceID: String, oneTimeKeyCount: Int = 50) {
        self.deviceID = deviceID
        self.oneTimeKeyCount = oneTimeKeyCount
    }
}

public struct E2EEExportKeysOperation: E2EECoreOperation {
    public typealias Response = E2EECreateAccountResult
    private let op = "export_unpublished_keys"
    public let accountPickle: String
    public let deviceID: String
    public let generateOneTimeKeys: Int

    public init(
        accountPickle: String,
        deviceID: String,
        generateOneTimeKeys: Int
    ) {
        self.accountPickle = accountPickle
        self.deviceID = deviceID
        self.generateOneTimeKeys = generateOneTimeKeys
    }
}

public struct E2EEPickleResult: Codable, Equatable, Sendable {
    public let accountPickle: String
}

public struct E2EEMarkKeysPublishedOperation: E2EECoreOperation {
    public typealias Response = E2EEPickleResult
    private let op = "mark_keys_published"
    public let accountPickle: String
    public init(accountPickle: String) { self.accountPickle = accountPickle }
}

public struct E2EEValidityResult: Codable, Equatable, Sendable {
    public let valid: Bool
}

public struct E2EEVerifyKeyOperation: E2EECoreOperation {
    public typealias Response = E2EEValidityResult
    private let op = "verify_key_object"
    public let object: E2EESignedKeyObject
    public init(object: E2EESignedKeyObject) { self.object = object }
}

public struct E2EECleartextPayload: Codable, Equatable, Sendable {
    public let bodyB64: String
    public let chatID: String
    public let clientTempID: String
    public let contentType: String
    public let envelopeType: String
    public let recipientDeviceID: String
    public let senderDeviceID: String
    public let senderUserID: String
    public let sentAtMs: Int64
}

public struct E2EEExpectedEnvelope: Codable, Equatable, Sendable {
    public let chatID: String
    public let clientTempID: String
    public let contentCommitment: String
    public let envelopeType: String
    public let recipientDeviceID: String
    public let senderDeviceID: String
    public let senderUserID: String
}

public struct E2EESealedMessage: Codable, Equatable, Sendable {
    public let algorithm: String
    public let contentCommitment: String
    public let ciphertextB64: String
    /// Core spelling is unpadded Base64. Backend wire hash is independently
    /// calculated lowercase SHA-256 hex and must never use this field directly.
    public let ciphertextHash: String
    public let envelopeID: String
    public let messageType: Int
}

public struct E2EEEncryptResult: Codable, Equatable, Sendable {
    public let message: E2EESealedMessage
    public let sessionID: String
    public let sessionPickle: String
    public let sessionGeneration: Int?
}

public struct E2EEOutboundEncryptOperation: E2EECoreOperation {
    public typealias Response = E2EEEncryptResult
    private let op = "outbound_encrypt"
    public let accountPickle: String
    public let payload: E2EECleartextPayload
    public let peerKey: E2EESignedKeyObject
}

public struct E2EESessionEncryptOperation: E2EECoreOperation {
    public typealias Response = E2EEEncryptResult
    private let op = "session_encrypt"
    public let payload: E2EECleartextPayload
    public let sessionPickle: String
}

public struct E2EEDecryptedPayload: Codable, Equatable, Sendable {
    public let payload: E2EECleartextPayload
    public let reportOpeningB64: String
}

public struct E2EEDecryptResult: Codable, Equatable, Sendable {
    public let accountPickle: String?
    public let decrypted: E2EEDecryptedPayload
    public let sessionGeneration: Int?
    public let sessionID: String
    public let sessionPickle: String
}

public struct E2EEInboundDecryptOperation: E2EECoreOperation {
    public typealias Response = E2EEDecryptResult
    private let op = "inbound_decrypt"
    public let accountPickle: String
    public let ciphertextB64: String
    public let expected: E2EEExpectedEnvelope
    public let messageType: Int
    public let peerCurve25519: String
}

public struct E2EESessionDecryptOperation: E2EECoreOperation {
    public typealias Response = E2EEDecryptResult
    private let op = "session_decrypt"
    public let ciphertextB64: String
    public let expected: E2EEExpectedEnvelope
    public let messageType: Int
    public let sessionPickle: String
}

public struct E2EESealResult: Codable, Equatable, Sendable {
    public let sealedB64: String
}

public struct E2EESealLocalCacheOperation: E2EECoreOperation {
    public typealias Response = E2EESealResult
    private let op = "seal_local_cache"
    public let aadB64: String
    public let plaintextB64: String
}

public struct E2EEOpenResult: Codable, Equatable, Sendable {
    public let plaintextB64: String
}

public struct E2EEOpenLocalCacheOperation: E2EECoreOperation {
    public typealias Response = E2EEOpenResult
    private let op = "open_local_cache"
    public let aadB64: String
    public let sealedB64: String
}

public struct E2EEVerifyDisclosureOperation: E2EECoreOperation {
    public typealias Response = E2EEValidityResult
    private let op = "verify_disclosure"
    public let bodyB64: String
    public let commitment: String
    public let metadata: E2EEExpectedEnvelope
    public let openingB64: String
}
