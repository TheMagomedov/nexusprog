import CryptoKit
import Foundation

public enum E2EEReleaseBlocker: String, CaseIterable, Hashable, Sendable {
    case messagingIntegration = "messaging_integration"
    case authenticatedBackendContract = "authenticated_backend_contract"
    case physicalCrossPlatformInterop = "physical_cross_platform_interop"
    case independentCryptoReviewAndProvenance =
        "independent_crypto_review_and_provenance"
}

public struct E2EEReleaseQualification: Equatable, Sendable {
    public let blockers: [E2EEReleaseBlocker]

    public var isApproved: Bool { blockers.isEmpty }

    fileprivate init(blockers: [E2EEReleaseBlocker]) {
        self.blockers = blockers
    }

    fileprivate static let currentlyBlocked = E2EEReleaseQualification(
        blockers: E2EEReleaseBlocker.allCases
    )
}

public enum E2EEActivationError: Error, Equatable, Sendable {
    case releaseQualificationBlocked(blockers: [E2EEReleaseBlocker])
}

public enum E2EEProtocolPolicy {
    public static let protocolName = "nexus-e2ee-v1"
    public static let algorithm = "vodozemac_olm_v1"
    public static let apiVersion = 2

    /// This is a release-reviewed source constant, not a runtime feature flag.
    public static let clientBuildReady = false
    public static let releaseQualification = E2EEReleaseQualification.currentlyBlocked

    /// A matching core or an enabled server capability cannot independently
    /// authorize activation or an availability claim.
    public static var activationAuthorized: Bool {
        clientBuildReady && releaseQualification.isApproved
    }

    /// Product/security approval is separate from technical activation.
    public static let marketingClaimAuthorized = false
}

enum E2EEReleaseGate {
    private static let canonicalVersionRequest = Data(
        #"{"op":"version"}"#.utf8
    )

    static func requireActivationAuthorized() throws {
        guard E2EEProtocolPolicy.activationAuthorized else {
            throw E2EEActivationError.releaseQualificationBlocked(
                blockers: E2EEProtocolPolicy.releaseQualification.blockers
            )
        }
    }

    static func requireCoreRequestAllowed(_ request: Data) throws {
        guard request == canonicalVersionRequest else {
            try requireActivationAuthorized()
            return
        }
    }
}

public enum E2EEWireError: Error, Equatable, Sendable {
    case invalidBase64
    case invalidCommitment
    case invalidKeyID
    case unsupportedProtocol
    case incompleteDevice
    case invalidEnvelope
    case ciphertextHashMismatch
    case fanoutMismatch
    case fanoutTooLarge
    case unavailable
}

public enum E2EEBase64 {
    public static func coreUnpadded(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "=", with: "")
    }

    public static func wireCanonical(_ data: Data) -> String {
        data.base64EncodedString()
    }

    public static func decodedStandard(
        _ value: String,
        maximumBytes: Int
    ) throws -> Data {
        guard !value.isEmpty,
              value.utf8.count <= ((maximumBytes + 2) / 3) * 4 + 4,
              value.unicodeScalars.allSatisfy({ scalar in
                  CharacterSet(
                      charactersIn:
                        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/="
                  ).contains(scalar)
              })
        else { throw E2EEWireError.invalidBase64 }
        var normalized = value
        let remainder = normalized.utf8.count % 4
        if remainder != 0 {
            normalized += String(repeating: "=", count: 4 - remainder)
        }
        guard let data = Data(base64Encoded: normalized),
              data.count <= maximumBytes
        else { throw E2EEWireError.invalidBase64 }
        return data
    }

    public static func canonicalCommitment(fromCore value: String) throws
        -> String
    {
        let bytes = try decodedStandard(value, maximumBytes: 32)
        guard bytes.count == 32 else { throw E2EEWireError.invalidCommitment }
        return wireCanonical(bytes)
    }

    public static func coreCommitment(fromWire value: String) throws -> String {
        let bytes = try decodedStandard(value, maximumBytes: 32)
        guard bytes.count == 32,
              wireCanonical(bytes) == value
        else { throw E2EEWireError.invalidCommitment }
        return coreUnpadded(bytes)
    }

    public static func lowercaseSHA256Hex(of value: Data) -> String {
        SHA256.hash(data: value).map { String(format: "%02x", $0) }.joined()
    }
}

public struct E2EEOneTimePrekeyUpload: Codable, Equatable, Sendable {
    public let keyID: Int
    public let publicKey: String
    public let signature: String
}

public struct E2EEDeviceBundleUpload: Codable, Equatable, Sendable {
    public let `protocol`: String
    public let registrationID: Int
    public let curve25519IdentityKey: String
    public let ed25519IdentityKey: String
    public let signedPrekeyID: Int
    public let signedPrekey: String
    public let signedPrekeySignature: String
    public let oneTimePrekeys: [E2EEOneTimePrekeyUpload]
}

public struct E2EEDeviceDirectoryEntry: Codable, Equatable, Sendable {
    public let deviceID: String
    public let userID: String
    public let registrationID: Int
    public let `protocol`: String
    public let curve25519IdentityKey: String
    public let ed25519IdentityKey: String
    public let signedPrekeyID: Int
    public let signedPrekey: String
    public let signedPrekeySignature: String
    public let oneTimePrekeyID: Int?
    public let oneTimePrekey: String?
    public let oneTimePrekeySignature: String?
}

public struct E2EEWireEnvelope: Codable, Equatable, Sendable {
    public let recipientDeviceID: String
    public let envelopeType: String
    public let sealedPayload: String
    public let contentCommitment: String
}

public struct E2EEFanoutRequest: Codable, Equatable, Sendable {
    public let chatID: String
    public let clientTempID: String
    public let envelopes: [E2EEWireEnvelope]
    public let ttlSeconds: Int?
}

public struct E2EEServerEnvelope: Codable, Equatable, Sendable {
    public let id: String
    public let envelopeID: String
    public let chatID: String
    public let clientTempID: String
    public let senderID: String
    public let senderDeviceID: String
    public let recipientDeviceID: String
    public let envelopeType: String
    public let sealedPayload: String
    public let ciphertextHash: String
    public let contentCommitment: String
}

public enum E2EEBackendAdapter {
    public static func wireKeyID(fromCore value: String) throws -> Int {
        let bytes = try decodedURLSafe(value)
        guard bytes.count == 8 else { throw E2EEWireError.invalidKeyID }
        var number: UInt64 = 0
        for byte in bytes { number = (number << 8) | UInt64(byte) }
        guard number < UInt64(Int32.max) else {
            throw E2EEWireError.invalidKeyID
        }
        return Int(number + 1)
    }

    public static func coreKeyID(fromWire value: Int) throws -> String {
        guard (1...Int(Int32.max)).contains(value) else {
            throw E2EEWireError.invalidKeyID
        }
        var number = UInt64(value - 1)
        var bytes = [UInt8](repeating: 0, count: 8)
        for index in stride(from: 7, through: 0, by: -1) {
            bytes[index] = UInt8(number & 0xff)
            number >>= 8
        }
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func bundleUpload(
        from core: E2EEDeviceKeyBundle,
        registrationID: Int
    ) throws -> E2EEDeviceBundleUpload {
        guard core.algorithm == E2EEProtocolPolicy.algorithm,
              (1...16_380).contains(registrationID),
              core.oneTimeKeys.count <= E2EECoreLimits.maximumOneTimeKeys
        else { throw E2EEWireError.invalidEnvelope }
        return try E2EEDeviceBundleUpload(
            protocol: E2EEProtocolPolicy.protocolName,
            registrationID: registrationID,
            curve25519IdentityKey: core.identityKey.curve25519,
            ed25519IdentityKey: core.identityKey.ed25519,
            signedPrekeyID: wireKeyID(fromCore: core.signedPrekey.keyID),
            signedPrekey: core.signedPrekey.key,
            signedPrekeySignature: core.signedPrekey.signatureEd25519,
            oneTimePrekeys: core.oneTimeKeys.map {
                E2EEOneTimePrekeyUpload(
                    keyID: try wireKeyID(fromCore: $0.keyID),
                    publicKey: $0.key,
                    signature: $0.signatureEd25519
                )
            }
        )
    }

    public static func corePeerKey(
        from device: E2EEDeviceDirectoryEntry
    ) throws -> E2EESignedKeyObject {
        guard device.protocol == E2EEProtocolPolicy.protocolName else {
            throw E2EEWireError.unsupportedProtocol
        }
        let usesOneTime = device.oneTimePrekeyID != nil
            || device.oneTimePrekey != nil
            || device.oneTimePrekeySignature != nil
        let keyID: Int
        let key: String
        let signature: String
        if usesOneTime {
            guard let id = device.oneTimePrekeyID,
                  let value = device.oneTimePrekey,
                  let signed = device.oneTimePrekeySignature
            else { throw E2EEWireError.incompleteDevice }
            keyID = id
            key = value
            signature = signed
        } else {
            keyID = device.signedPrekeyID
            key = device.signedPrekey
            signature = device.signedPrekeySignature
        }
        guard !device.deviceID.isEmpty, !device.userID.isEmpty else {
            throw E2EEWireError.incompleteDevice
        }
        return E2EESignedKeyObject(
            algorithm: E2EEProtocolPolicy.algorithm,
            deviceID: String(device.registrationID),
            identityCurve25519: device.curve25519IdentityKey,
            identityEd25519: device.ed25519IdentityKey,
            key: key,
            keyID: try coreKeyID(fromWire: keyID),
            keyType: usesOneTime ? "one_time_key" : "signed_prekey",
            version: 1,
            signatureEd25519: signature
        )
    }

    public static func wireEnvelope(
        from message: E2EESealedMessage,
        recipientDeviceID: String
    ) throws -> E2EEWireEnvelope {
        let type = switch message.messageType {
        case 0: "prekey"
        case 1: "message"
        default: throw E2EEWireError.invalidEnvelope
        }
        let ciphertext = try E2EEBase64.decodedStandard(
            message.ciphertextB64,
            maximumBytes: E2EECoreLimits.plaintextBytes
        )
        guard !recipientDeviceID.isEmpty, !ciphertext.isEmpty else {
            throw E2EEWireError.invalidEnvelope
        }
        return E2EEWireEnvelope(
            recipientDeviceID: recipientDeviceID,
            envelopeType: type,
            sealedPayload: message.ciphertextB64,
            contentCommitment: try E2EEBase64.canonicalCommitment(
                fromCore: message.contentCommitment
            )
        )
    }

    public static func expectedEnvelope(
        from envelope: E2EEServerEnvelope
    ) throws -> E2EEExpectedEnvelope {
        guard !envelope.senderDeviceID.isEmpty, !envelope.senderID.isEmpty,
              envelope.envelopeType == "prekey"
                || envelope.envelopeType == "message"
        else { throw E2EEWireError.invalidEnvelope }
        return E2EEExpectedEnvelope(
            chatID: envelope.chatID,
            clientTempID: envelope.clientTempID,
            contentCommitment: try E2EEBase64.coreCommitment(
                fromWire: envelope.contentCommitment
            ),
            envelopeType: envelope.envelopeType,
            recipientDeviceID: envelope.recipientDeviceID,
            senderDeviceID: envelope.senderDeviceID,
            senderUserID: envelope.senderID
        )
    }

    public static func verifyCiphertextHash(
        of envelope: E2EEServerEnvelope
    ) throws {
        let ciphertext = try E2EEBase64.decodedStandard(
            envelope.sealedPayload,
            maximumBytes: E2EECoreLimits.plaintextBytes
        )
        let expected = E2EEBase64.lowercaseSHA256Hex(of: ciphertext)
        guard envelope.ciphertextHash.count == 64,
              envelope.ciphertextHash == envelope.ciphertextHash.lowercased(),
              envelope.ciphertextHash == expected
        else { throw E2EEWireError.ciphertextHashMismatch }
    }

    public static func validateExactFanout(
        _ request: E2EEFanoutRequest,
        expectedDeviceIDs: Set<String>
    ) throws {
        guard !request.chatID.isEmpty, !request.clientTempID.isEmpty,
              (1...32).contains(request.envelopes.count)
        else { throw E2EEWireError.invalidEnvelope }
        let recipients = request.envelopes.map(\.recipientDeviceID)
        guard Set(recipients).count == recipients.count,
              Set(recipients) == expectedDeviceIDs
        else { throw E2EEWireError.fanoutMismatch }
        var total = 0
        for envelope in request.envelopes {
            let bytes = try E2EEBase64.decodedStandard(
                envelope.sealedPayload,
                maximumBytes: E2EECoreLimits.plaintextBytes
            )
            total += bytes.count
            _ = try E2EEBase64.coreCommitment(
                fromWire: envelope.contentCommitment
            )
        }
        guard total <= E2EECoreLimits.requestBytes else {
            throw E2EEWireError.fanoutTooLarge
        }
    }

    private static func decodedURLSafe(_ value: String) throws -> Data {
        guard !value.isEmpty,
              value.unicodeScalars.allSatisfy({ scalar in
                  CharacterSet(
                      charactersIn:
                        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_="
                  ).contains(scalar)
              })
        else { throw E2EEWireError.invalidKeyID }
        var normalized = value
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = normalized.utf8.count % 4
        if remainder != 0 {
            normalized += String(repeating: "=", count: 4 - remainder)
        }
        guard let data = Data(base64Encoded: normalized) else {
            throw E2EEWireError.invalidKeyID
        }
        return data
    }
}

public struct E2EEAvailability: Equatable, Sendable {
    public let coreVersion: E2EECoreVersion?
    public let serverEnabled: Bool

    public init(
        coreVersion: E2EECoreVersion?,
        serverEnabled: Bool
    ) {
        self.coreVersion = coreVersion
        self.serverEnabled = serverEnabled
    }

    public var clientBuildReady: Bool {
        E2EEProtocolPolicy.clientBuildReady
    }

    public var releaseQualification: E2EEReleaseQualification {
        E2EEProtocolPolicy.releaseQualification
    }

    public var isAvailable: Bool {
        E2EEProtocolPolicy.activationAuthorized
            && coreVersion?.apiVersion == E2EEProtocolPolicy.apiVersion
            && coreVersion?.algorithm == E2EEProtocolPolicy.algorithm
            && serverEnabled
    }

    public func requireAvailable() throws {
        try E2EEReleaseGate.requireActivationAuthorized()
        guard isAvailable else { throw E2EEWireError.unavailable }
    }
}
